# shellcheck shell=bash
# lib/x-owners.sh — `deploys owners`: who looks after which project (a person, a team, a rota: free text), and
# `deploys digest --by-owner`: the digest of the journal per owner, so each owner sees their own deploys and failures.
#
#   deploys owners [list] [--json]          every project seen, with its owner ("-" for none)
#   deploys owners set <project> <owner>    <project> is a name, <platform>:<name>, or a prefix with * (shop-*)
#   deploys owners remove <project>
#
# The list lives in owners.json ({"owners": {"shop": "team-web", "vercel:api": "team-api", "shop-*": "team-web"}}). The most
# exact entry wins: platform:name, then the name, then the longest prefix (of two as long, the first in A–Z order). Nothing is deployed. Sourced by deploys; uses
# CONFIG_DIR, journal_file, atomic_write, die, die_usage, json.
# x-command: owners | who looks after which project (owners.json); digest --by-owner groups the digest by them | deploys owners [list] [--json] | set <project> <owner> | remove <project>

owners_file() { echo "$CONFIG_DIR/owners.json"; }
owners_load() { jq -c 'if (.owners | type) == "object" then .owners | with_entries(select(.value | type == "string")) else {} end' "$(owners_file)" 2>/dev/null || echo '{}'; }

# The jq definition of the owner of a {platform, name} under the map $o (null when none).
OWNERS_JQ='def owner($o): . as $p | ((($p.platform // "") | tostring | ascii_downcase) + ":" + (($p.name // "") | tostring)) as $q
  | ($o[$q] // $o[($p.name // "") | tostring]
     // ([$o | to_entries[] | select(.key | endswith("*")) | select(.key[:-1] as $k | ((($p.name // "") | tostring) | startswith($k)) or ($q | startswith($k)))]
         | sort_by([-(.key | length), .key]) | .[0].value)
     // null);'

# owners_digest_from <now> <days> <owners map>: stdin is the journal; [{owner, deploys, failures, projects}] busiest first.
owners_digest_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson o "$3" "$OWNERS_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def started: .followUp != true and ((.result == "live" and (.platform | IN("cli", "claude", "disk") | not)) or (.result == "other" and ((.detail // "") | tostring | test("^Started"))));
    ($now - $days * 86400) as $since
    | [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t >= $since and .t <= $now)
        | select(started or .result == "failed") | . + {owner: owner($o)} ]
    | group_by(.owner // "")
    | map({owner:.[0].owner, deploys:(map(select(started)) | length), failures:(map(select(.result == "failed")) | length),
           projects:(map(.name // "" | tostring) | unique)})
    | sort_by(.owner == null, -.deploys, -.failures, .owner)'
}

# owners_kgroup <rows> <k>: the rows when at least k owners are named, else one row for all (owner "all", k-anonymity:
# a works council may not want a view per person in a small team). k empty or 0: the rows as they are. Pure.
owners_kgroup() {
  jq -c --argjson k "${2:-0}" 'if $k > 0 and ([.[] | select(.owner != null)] | length) < $k
    then [{owner:"all", grouped:true, deploys:(map(.deploys) | add // 0), failures:(map(.failures) | add // 0), projects:(map(.projects[]) | unique)}] else . end' <<<"$1"
}

# owners_digest <days>: the digest per owner, text or JSON (json=1). Called by digest_main for --by-owner.
owners_digest() {
  local days="$1" jf out; jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  out="$(owners_digest_from "$(date +%s)" "$days" "$(owners_load)" < "$jf")" || die "Could not read the journal"
  out="$(owners_kgroup "$out" "${OWNERS_MIN_GROUP:-0}")"
  ! jq -e '.[0].grouped' <<<"$out" >/dev/null 2>&1 || [ "${json:-0}" = 1 ] || echo "Fewer than $OWNERS_MIN_GROUP owners: only the totals (--min-group)."
  if [ "${json:-0}" = 1 ]; then jq -c --argjson d "$days" '{days:$d, byOwner:.}' <<<"$out"; return 0; fi
  echo "Digest of the last $days day(s) by owner (owners.json):"
  if [ "$(jq length <<<"$out")" = 0 ]; then echo "  Nothing in the journal for this time."; return 0; fi
  jq -r '.[] | "  \(.owner // "no owner"): \(.deploys) deploy\(if .deploys == 1 then "" else "s" end), \(.failures) failed (\(.projects | .[0:6] | join(", "))\(if (.projects | length) > 6 then ", ..." else "" end))"' <<<"$out"
  if jq -e 'any(.[]; .owner == null)' <<<"$out" >/dev/null; then echo "Give a project an owner: deploys owners set <project> <owner>"; fi
}

owners_list() {
  local o names
  o="$(owners_load)"
  names="$(sort -u "$CONFIG_DIR/names" 2>/dev/null || true)"
  # the projects seen, plus the entries that name no project seen (a platform:name, a prefix, one not read yet)
  printf '%s\n' "$names" | jq -Rn --argjson o "$o" "$OWNERS_JQ"'
    [inputs | select(length > 0) | {name:., owner:({name:.} | owner($o))}] as $seen
    | $seen + [$o | to_entries[] | select(.key as $k | $seen | map(.name) | index($k) | not) | {name:.key, owner:.value, entry:true}]' > "$CONFIG_DIR/.owners.$$" || { rm -f "$CONFIG_DIR/.owners.$$"; die "Could not read owners.json"; }
  # An owner who is away today (deploys deputies): the stand-in goes next to them, as "deputy".
  if [ -s "$CONFIG_DIR/deputies.json" ]; then
    declare -F deputies_load >/dev/null || . "$(dirname "${BASH_SOURCE[0]}")/x-deputies.sh"
    jq -c --argjson d "$(deputies_load)" --arg t "$(deputies_today)" "$DEPUTIES_JQ"'map(if .owner and $d[.owner] and ($d[.owner] | dstate($t)) == "now" then . + {deputy:$d[.owner].deputy} else . end)' \
      "$CONFIG_DIR/.owners.$$" > "$CONFIG_DIR/.owners.$$.d" 2>/dev/null && mv "$CONFIG_DIR/.owners.$$.d" "$CONFIG_DIR/.owners.$$" || rm -f "$CONFIG_DIR/.owners.$$.d"
  fi
  if [ "${json:-0}" = 1 ]; then jq -c . "$CONFIG_DIR/.owners.$$"
  elif [ "$(jq length "$CONFIG_DIR/.owners.$$")" = 0 ]; then echo "No owners yet, and no project seen (deploys changed reads the names). Set one: deploys owners set <project> <owner>"
  else jq -r '.[] | [.name + (if .entry then " (entry)" else "" end), (.owner // "-") + (if .deputy then " (away: \(.deputy))" else "" end)] | @tsv' "$CONFIG_DIR/.owners.$$" | awk -F'\t' '{ printf "  %-32s %s\n", $1, $2 }'; fi
  rm -f "$CONFIG_DIR/.owners.$$"
}

# A damaged owners.json reads as empty: writing over it would leave only the new entry.
owners_check() {
  [ ! -s "$(owners_file)" ] || jq -e 'type == "object" and ((.owners // {}) | type) == "object"' "$(owners_file)" >/dev/null 2>&1 ||
    die "$(owners_file) is damaged: nothing was changed. Fix it first (deploys lint)."
}

x_owners_main() {
  local sub="${1:-list}" f; f="$(owners_file)"
  [ "$#" -eq 0 ] || shift
  case "$sub" in
    list) [ "$#" = 0 ] || die_usage "Usage: deploys owners [list] [--json]"; owners_list ;;
    set)
      [ "$#" = 2 ] || die_usage "Usage: deploys owners set <project> <owner> (an owner with spaces goes in quotes)"
      [[ "$1" =~ ^[A-Za-z0-9._-]+(:[A-Za-z0-9._-]+)?\*?$ ]] || die_usage "\"$1\" is no project name (a name, platform:name, or a prefix with *)"
      [ "${#2}" -le 80 ] && [[ "$2" =~ ^[^[:cntrl:]]+$ ]] || die_usage "The owner is a line of text, 80 characters at most"
      owners_check
      # The platform as the lookup writes it ("Vercel:api" is vercel:api).
      local p="$1"; case "$p" in *:*) p="$(printf '%s' "${p%%:*}" | tr '[:upper:]' '[:lower:]'):${p#*:}" ;; esac
      jq -n --argjson o "$(owners_load)" --arg p "$p" --arg w "$2" '{owners:($o + {($p): $w})}' | atomic_write "$f" || die "Could not write $f"
      echo "$p: $2" ;;
    remove)
      [ "$#" = 1 ] || die_usage "Usage: deploys owners remove <project>"
      owners_check
      # The key as typed first (entries written by hand), then the way `set` writes it (platform in lower case).
      local rk="$1"
      owners_load | jq -e --arg p "$rk" 'has($p)' >/dev/null || { case "$rk" in *:*) rk="$(printf '%s' "${rk%%:*}" | tr '[:upper:]' '[:lower:]'):${rk#*:}" ;; esac; }
      owners_load | jq -e --arg p "$rk" 'has($p)' >/dev/null || die "No owner set for \"$1\" (deploys owners)"
      jq -n --argjson o "$(owners_load)" --arg p "$rk" '{owners:($o | del(.[$p]))}' | atomic_write "$f" || die "Could not write $f"
      echo "$rk has no owner any more." ;;
    *) die_usage "Usage: deploys owners [list] [--json] | set <project> <owner> | remove <project>" ;;
  esac
}
