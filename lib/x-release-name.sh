# shellcheck shell=bash
# lib/x-release-name.sh — `deploys release-name`: a short, stable name for a deploy, easier to talk about than a SHA.
#
#   deploys release-name [<seed>] [--days 7] [--json]
#
# The name is made from the seed (a SHA, a version, any text) alone: the same seed always gives the same name, on every
# Mac. Without a seed, the deploys of the journal's last --days days (the ones `deploys shipped` lists) get their names.
# Reads only; it changes nothing. Sourced by deploys; uses shipped_from (lib/x-shipped.sh), journal_file, die, die_usage.
# x-command: release-name | a short stable name for a deploy (or any SHA), from the journal | deploys release-name [<seed>] [--days 7] [--json]

# release_name_of <seed>: "Calm Heron".
release_name_of() {
  local adj noun h
  adj=(Amber Brisk Calm Clever Crisp Daring Eager Fancy Gentle Golden Happy Jolly Keen Lively Lucky Merry Mighty Nimble Noble Plucky Quick Quiet Rapid Rosy Silent Smooth Snowy Steady Sunny Swift Vivid Witty)
  noun=(Badger Beacon Bison Comet Cricket Dolphin Falcon Fern Finch Fox Glacier Harbor Heron Ibis Jaguar Kestrel Lark Lynx Maple Marten Meadow Otter Panda Pebble Pine Puffin Quail Raven Robin Sparrow Willow Wren)
  h="$(printf '%s' "$1" | cksum | cut -d' ' -f1)"
  printf '%s %s' "${adj[$((h % 32))]}" "${noun[$(((h / 32) % 32))]}"
}

x_release_name_main() {
  local usage='Usage: deploys release-name [<seed>] [--days 7] [--json]' seed="" days=7 jf now
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$seed" ] || die_usage "$usage"; seed="$1" ;;
    esac
    shift
  done
  [ "$days" -le 366 ] || die_usage "--days: 366 at most"
  if [ -n "$seed" ]; then
    if [ "${json:-0}" = 1 ]; then jq -cn --arg s "$seed" --arg n "$(release_name_of "$seed")" '{seed:$s, name:$n}'
    else release_name_of "$seed"; echo; fi
    return 0
  fi
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  local rows line at plat name key out="[]" text=""
  rows="$(shipped_from "$now" "$days" "" < "$jf" | jq -r '.deploys[] | [.at, .platform, .name, (.sha // .deployId // .at)] | @tsv')"
  while IFS=$'\t' read -r at plat name key; do
    [ -n "$at" ] || continue
    line="$(release_name_of "$key")"
    text="$text$(printf '%s  %s/%s  %s' "${at:0:16}" "$plat" "$name" "$line")"$'\n'
    out="$(jq -c --arg at "$at" --arg p "$plat" --arg n "$name" --arg k "$key" --arg r "$line" '. + [{at:$at, platform:$p, project:$n, key:$k, name:$r}]' <<<"$out")"
  done <<<"$rows"
  if [ "${json:-0}" = 1 ]; then jq -c '{releases: .}' <<<"$out"
  elif [ -z "$text" ]; then echo "No deploy with a pull request list in the journal for the last $days days."
  else printf '%s' "$text"; fi
}
