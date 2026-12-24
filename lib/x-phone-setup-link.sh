# shellcheck shell=bash
# lib/x-phone-setup-link.sh — `deploys phone-setup-link`: a link that fills in the iPhone app's setup (which hosts, the
# Vercel team, GitHub organizations, the repos with a deploy-center.json, a label) and never carries a key:
#
#   deploys phone-setup-link --provider vercel --provider github --vercel-team team_x1 --team-repo acme/shop --label "Acme web"
#   deploys phone-setup-link --from-config            # the providers switched on here and the repos of `deploys team`
#   deploys phone-setup-link check '<link>' [--json]  # what a link would fill in, or why it is refused
#
#   deploycenter://setup?v=1&providers=vercel,github&vercelTeam=team_x1&teamRepo=acme%2Fshop&label=Acme%20web
#
# A link is refused whole when a name sounds like a key (token, key, secret, password, auth), a value looks like one
# (a known key prefix such as ghp_ or vercel_, or, outside org and repo names, 32 and more letters, digits, _ and - in a
# row), a name is unknown or a
# value does not fit. Each person still adds their own keys on the phone. For a QR code: qrencode -t ansiutf8 '<link>'.
# The same rules as ios/App/SetupLink.swift; both are tested against ios/Tests/fixtures/setup-link/cases.json.
# Sourced by deploys; uses enabled_providers, team_repo_named, die, die_usage, json.
# x-command: phone-setup-link | a setup link for the iPhone app (hosts, Vercel team, GitHub orgs, team repos, label) that never holds a key; check one | deploys phone-setup-link [--provider vercel|render|github]... [--vercel-team <id>] [--github-org <org>]... [--team-repo <owner/name>]... [--label <text>] [--from-config] [--json] | check <link> [--json]

SETUP_LINK_PROVIDERS="vercel render github"

# The rules, in jq, on [[name, value], …] (decoded): {ok:true, fields} or {ok:false, code}. The first problem wins:
# a key-like name or value, an unknown name, then version, providers, vercelTeam, githubOrg, teamRepo, label.
SETUP_LINK_JQ='
  def keyname: ascii_downcase | test("token|key|secret|password|passwd|auth");
  def keyprefix: test("^(vercel_|rnd_|ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|sk-|xox[abpr]-)");
  def keyvalue: keyprefix or test("[A-Za-z0-9_-]{32,}");
  # Organization and repository names may be long: there only a known prefix counts (their form is checked below).
  def lookslikekey: if .[0] == "githubOrg" or .[0] == "teamRepo" then (.[1] | split("/") | any(keyprefix)) else (.[1] | keyvalue) end;
  def known: IN("v","providers","vercelTeam","githubOrg","teamRepo","label");
  def all($n): [.[] | select(.[0] == $n) | .[1]];
  . as $p
  | ([$p[] | select(.[0] | keyname) | "key"] + [$p[] | select(lookslikekey) | "key"]
     + [$p[] | select(.[0] | known | not) | "unknown:" + .[0]]) as $early
  | if $early != [] then {ok:false, code:$early[0]}
    else
      ($p | all("v")) as $v
      | ($p | all("providers") | map(split(",")[]) ) as $pr
      | ($pr | reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end)) as $prov
      | ($p | all("vercelTeam")) as $vt
      | ($p | all("githubOrg") | reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end)) as $go
      | ($p | all("teamRepo") | reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end)) as $tr
      | ($p | all("label")) as $lb
      | if $v != ["1"] then {ok:false, code:"version"}
        elif $prov == [] or ($prov | any(IN("vercel","render","github") | not)) then {ok:false, code:"providers"}
        elif ($vt | length) > 1 or ($vt | any(test("^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$") | not)) then {ok:false, code:"vercelTeam"}
        elif ($go | length) > 20 or ($go | any(test("^[A-Za-z0-9][A-Za-z0-9-]{0,38}$") | not)) then {ok:false, code:"githubOrg"}
        elif ($tr | length) > 20 or ($tr | any(test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") | not)) then {ok:false, code:"teamRepo"}
        elif ($lb | length) > 1 or ($lb | any(length < 1 or length > 40 or test("[\u0000-\u001f\u007f]"))) then {ok:false, code:"label"}
        else {ok:true, fields:{providers:([("vercel","render","github") as $k | select($prov | index([$k])) | $k]),
               vercelTeam:($vt[0] // null), githubOrgs:$go, teamRepos:$tr, label:($lb[0] // null)}} end end'

# setup_link_parse <link>: the rules' answer as one JSON line.
setup_link_parse() {
  local l="$1" q pairs
  if [ "${#l}" -gt 2000 ]; then echo '{"ok":false,"code":"length"}'; return 0; fi
  case "$l" in deploycenter://setup\?*) q="${l#deploycenter://setup\?}" ;; *) echo '{"ok":false,"code":"scheme"}'; return 0 ;; esac
  # name=value pairs, split on & and the first =, then %XX decoded (perl, as af_mask: on every Mac).
  pairs="$(printf '%s' "$q" | tr '&' '\n' | grep . | perl -ne 'chomp; my ($n, $v) = split(/=/, $_, 2); $v = "" unless defined $v;
      for ($n, $v) { s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge; s/([\\"])/\\$1/g; s/([\x00-\x1f\x7f])/sprintf("\\u%04x", ord($1))/ge }
      print "[\"$n\",\"$v\"]\n";' | jq -s -c .)" || pairs='null'
  jq -c "$SETUP_LINK_JQ" <<<"$pairs" 2>/dev/null || echo '{"ok":false,"code":"unreadable"}'
}

# setup_link_build <fields JSON>: the link, in one fixed order so the Mac and the phone write the same text.
setup_link_build() {
  jq -r '"deploycenter://setup?v=1&providers=\(.providers | join(","))"
    + (if .vercelTeam then "&vercelTeam=\(.vercelTeam | @uri)" else "" end)
    + ([.githubOrgs[] | "&githubOrg=\(@uri)"] | join(""))
    + ([.teamRepos[] | "&teamRepo=\(@uri)"] | join(""))
    + (if .label then "&label=\(.label | @uri)" else "" end)' <<<"$1"
}

setup_link_says() {
  case "$1" in
    key) echo "a name or a value looks like a key: a setup link never carries one" ;;
    unknown:*) echo "the link names \"${1#unknown:}\", which the setup does not know" ;;
    version) echo "the link is not version 1 (v=1)" ;;
    providers) echo "providers is vercel, render or github, at least one" ;;
    vercelTeam) echo "vercelTeam is one team ID or slug" ;;
    githubOrg) echo "githubOrg is a GitHub organization name (at most 20)" ;;
    teamRepo) echo "teamRepo is owner/name (at most 20)" ;;
    label) echo "label is one text of 1 to 40 characters" ;;
    length) echo "the link is longer than 2000 characters" ;;
    scheme) echo "a setup link starts with deploycenter://setup?" ;;
    *) echo "the link cannot be read" ;;
  esac
}

x_phone_setup_link_main() {
  local usage="Usage: deploys phone-setup-link [--provider vercel|render|github]... [--vercel-team <id>] [--github-org <org>]... [--team-repo <owner/name>]... [--label <text>] [--from-config] [--json] | check <link> [--json]"
  local r
  if [ "${1:-}" = check ]; then
    [ "$#" -eq 2 ] || die_usage "$usage"
    r="$(setup_link_parse "$2")"
    if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"
    elif [ "$(jq -r .ok <<<"$r")" = true ]; then
      jq -r '.fields | "The link fills in:",
        "  Hosts:        \(.providers | join(", "))",
        "  Vercel team:  \(.vercelTeam // "-")",
        "  GitHub orgs:  \(if .githubOrgs == [] then "-" else .githubOrgs | join(", ") end)",
        "  Team repos:   \(if .teamRepos == [] then "-" else .teamRepos | join(", ") end)",
        "  Label:        \(.label // "-")",
        "No key: each person adds their own on the phone."' <<<"$r"
    else echo "Refused: $(setup_link_says "$(jq -r .code <<<"$r")")"; return 1; fi
    return 0
  fi
  local provs="" team="" orgs="" repos="" label="" from=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --provider) provs="$provs ${2:-}"; shift ;;
      --vercel-team) [ -z "$team" ] || die_usage "--vercel-team once"; team="${2:-}"; shift ;;
      --github-org) orgs="$orgs${2:-}"$'\n'; shift ;;
      --team-repo) repos="$repos${2:-}"$'\n'; shift ;;
      --label) label="${2:-}"; shift ;;
      --from-config) from=1 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  if [ -n "$from" ]; then
    local p
    for p in $(enabled_providers); do case " $SETUP_LINK_PROVIDERS " in *" $p "*) provs="$provs $p" ;; esac; done
    repos="$repos$(team_repo_named 2>/dev/null)"$'\n'
  fi
  [ -n "${provs// /}" ] || die_usage "name at least one --provider (vercel, render, github), or --from-config"
  local fields link
  fields="$(jq -n -c --arg p "$provs" --arg t "$team" --arg o "$orgs" --arg r "$repos" --arg l "$label" '
    def uniq: reduce .[] as $x ([]; if index([$x]) then . else . + [$x] end);
    {providers: ([("vercel","render","github") as $k | select($p | split(" ") | index([$k])) | $k]
                 + [$p | split(" ")[] | select(. != "" and (IN("vercel","render","github") | not))] | uniq),
     vercelTeam: (if $t == "" then null else $t end),
     githubOrgs: ($o | split("\n") | map(select(. != "")) | uniq), teamRepos: ($r | split("\n") | map(select(. != "")) | uniq),
     label: (if $l == "" then null else $l end)}')"
  link="$(setup_link_build "$fields")"
  # The link is checked with the rules the phone uses: what the phone would refuse is not written.
  r="$(setup_link_parse "$link")"
  [ "$(jq -r .ok <<<"$r")" = true ] || die "$(setup_link_says "$(jq -r .code <<<"$r")")"
  if [ "${json:-0}" = 1 ]; then jq -c --arg link "$link" '{link: $link, fields}' <<<"$r"
  else
    printf '%s\n' "$link"
    command -v qrencode >/dev/null 2>&1 && echo "QR code: qrencode -t ansiutf8 '$link'" >&2
    echo "No key in it: each person adds their own on the phone." >&2
  fi
}
