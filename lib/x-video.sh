# shellcheck shell=bash
# lib/x-video.sh — `deploys video`: the cuts of the video editor (OpenMontage's edit_decisions.json).
#
#   deploys video list --dir <folder>... [--json]   every edit_decisions.json below the folders
#   deploys video show <file> [--json]              the cuts: in, out, speed, length on the timeline
#   deploys video open <file>                       open the cut in Deploy Center's video editor
#   deploys video check <file> [--exit-zero] [--json]
#
# The rules are the app's (app/VideoEditor.swift, app/VideoFiles.swift): a speed of 0 or less counts as 1, the length is
# that of the main track (no `layer`, or "primary"), a source is an asset id of asset_manifest*.json (beside the cut or
# one folder up) or a path, looked up beside the cut and up to two folders up. Reads only. Sourced by deploys; uses die,
# die_usage, json.
# x-command: video | the cuts of the video editor (edit_decisions.json): list, show, open, check | deploys video list --dir <folder>... | show <file> | open <file> | check <file> [--exit-zero] [--json]

# shellcheck disable=SC2016,SC2154  # $ in the single quotes is jq's; json is set by deploys
VD_USAGE='Usage: deploys video list --dir <folder>... | show <file> | open <file> | check <file> [--exit-zero] [--json]'
VD_DEFS='def n: if type=="number" then . else 0 end;
  def s: if type=="string" then . else "" end;
  def iscut: type=="object" and (.cuts|type)=="array" and all(.cuts[]; type=="object");
  def clip: {id:(.id|s), source:(.source|s), in:(.in_seconds|n), out:(.out_seconds|n), speed:((.speed|n) as $v | if $v>0 then $v else 1 end),
    overlay:((.layer|type)=="string" and .layer!="primary")} | .length=(([0, .out-.in]|max)/.speed);
  def r2: .*100|round/100;
  def total: [.cuts[]|clip|select(.overlay|not)|.length]|add // 0|r2;
  def format: .metadata|if type=="object" then .resolution|s else "" end;'

# vd_path <file>: the absolute path of a file that exists, or die.
vd_path() {
  [ -f "$1" ] || die "No such file: $1"
  case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "$PWD" "${1#./}" ;; esac
}
vd_cut() { jq -e "$VD_DEFS iscut" "$1" >/dev/null 2>&1; }

vd_list() {
  [ "$#" -gt 0 ] || die_usage "$VD_USAGE"
  local d f out=""
  local -a dirs=()
  while [ "$#" -gt 0 ]; do
    [ "$1" = --dir ] && [ -n "${2:-}" ] || die_usage "$VD_USAGE"
    d="$2"; shift 2
    [ -d "$d" ] || die "No such folder: $d"
    case "$d" in /*) ;; *) d="$PWD/${d#./}" ;; esac
    dirs+=("${d%/}/")
  done
  while IFS= read -r -d '' f; do
    if ! vd_cut "$f"; then echo "Not a cut, left out: $f" >&2; continue; fi
    out="$out$(jq -c --arg p "$f" "$VD_DEFS"' {path:$p, cuts:(.cuts|length), seconds:total, format:format}' "$f")
"
  done < <(find "${dirs[@]}" \( -name .git -o -name node_modules \) -prune -o -type f -name edit_decisions.json -print0 2>/dev/null | sed 's|//*|/|g' | sort -zu)
  if [ "$json" = 1 ]; then printf '%s' "$out" | jq -s .; return 0; fi
  [ -n "$out" ] || { echo "No edit_decisions.json found."; return 0; }
  printf '%s' "$out" | jq -r '"\(.path)\t\(.cuts) cuts\t\(.seconds) s\t\(if .format=="" then "-" else .format end)"'
}

vd_show() {
  local f; f="$(vd_path "$1")" || exit 1
  vd_cut "$f" || die "Not a cut (no readable JSON with \"cuts\"): $f"
  local r; r="$(jq --arg p "$f" "$VD_DEFS"' {path:$p, format:format, seconds:total, cuts:[.cuts[]|clip|.length|=r2]}' "$f")"
  if [ "$json" = 1 ]; then printf '%s\n' "$r"; return 0; fi
  jq -r '(["#","id","in","out","speed","length","source"]|@tsv),
    (.cuts|to_entries[]|[.key+1, .value.id, .value.in, .value.out, .value.speed, "\(.value.length)\(if .value.overlay then " (overlay)" else "" end)", .value.source]|@tsv),
    "\(.cuts|length) cuts, \(.seconds) s, \(if .format=="" then "-" else .format end)"' <<<"$r"
}

vd_open() {
  local f; f="$(vd_path "$1")" || exit 1
  case "$f" in *.[jJ][sS][oO][nN]) ;; *) die "The editor opens .json files only: $f" ;; esac
  command -v open >/dev/null 2>&1 || die "video open needs macOS with Deploy Center."
  command open "deploycenter://video?path=$(jq -rn --arg p "$f" '$p|@uri')" || die "Could not open the editor. Is Deploy Center installed?"
}

vd_check() {
  local f exit_zero=0; f="$(vd_path "$1")" || exit 1; shift
  while [ "$#" -gt 0 ]; do [ "$1" = --exit-zero ] || die_usage "$VD_USAGE"; exit_zero=1; shift; done
  local r
  if vd_cut "$f"; then
    local dir m s p base found assets='{}' one
    local -a missing=()
    dir="$(dirname "$f")"
    # The folder above is read second, so it wins on an id both know, as in the app.
    for m in "$dir"/asset_manifest*.json "$(dirname "$dir")"/asset_manifest*.json; do
      [ -f "$m" ] || continue
      one="$(jq -c '[.assets[]? | select((.id|type)=="string" and (.path|type)=="string") | {(.id):.path}] | add // {}' "$m" 2>/dev/null)" || continue
      assets="$(jq -cn --argjson a "$assets" --argjson b "${one:-null}" '$a + ($b // {})')"
    done
    while IFS= read -r -d '' s; do
      p="$(jq -r --arg s "$s" '.[$s] // $s' <<<"$assets")"; found=0
      case "$p" in
        /*) [ ! -e "$p" ] || found=1 ;;
        *) base="$dir"; for _ in 1 2 3; do [ ! -e "$base/$p" ] || found=1; base="$(dirname "$base")"; done ;;
      esac
      [ "$found" = 1 ] || missing+=("$s")
    done < <(jq -j '[.cuts[].source | select(type=="string" and . != "")] | unique[] | . + "\u0000"' "$f")
    r="$(jq --arg p "$f" "$VD_DEFS"' $ARGS.positional as $gone | {path:$p, problems:[.cuts|to_entries[]
      | "cut \(.key+1)\(.value.id|s|if .=="" then "" else " (\(.))" end): " as $at | .value
      | (if (.source|s)=="" then "no source" elif (.source|IN($gone[])) then "source not found: \(.source)" else empty end),
        (if (.out_seconds|n) <= (.in_seconds|n) then "out is not after in" else empty end),
        (if (.speed|n) < 0 then "speed is negative" else empty end)
      | $at + .]} | .ok = (.problems == [])' "$f" --args ${missing[@]+"${missing[@]}"})"
  else
    r="$(jq -n --arg p "$f" '{path:$p, problems:["not readable JSON with a list of cuts"], ok:false}')"
  fi
  if [ "$json" = 1 ]; then printf '%s\n' "$r"
  else jq -r 'if .ok then "ok: \(.path)" else .problems[] end' <<<"$r"; fi
  [ "$exit_zero" = 1 ] || jq -e .ok >/dev/null <<<"$r"
}

x_video_main() {
  local sub="${1:-}"; [ "$#" = 0 ] || shift
  case "$sub" in
    list) vd_list "$@" ;;
    show) [ "$#" = 1 ] || die_usage "$VD_USAGE"; vd_show "$1" ;;
    open) [ "$#" = 1 ] || die_usage "$VD_USAGE"; vd_open "$1" ;;
    check) [ "$#" -ge 1 ] || die_usage "$VD_USAGE"; vd_check "$@" ;;
    *) die_usage "$VD_USAGE" ;;
  esac
}
