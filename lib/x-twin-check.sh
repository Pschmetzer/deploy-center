# shellcheck shell=bash
# lib/x-twin-check.sh — `deploys twin-check <web> <api>`: does the waiting frontend use something the live backend
# does not deliver yet?
#
#   deploys twin-check <web> <api> [--json]
#
# Compares what waits on both (live commit to branch head, GitHub compare). A finding is a route or a field name that
# the waiting backend code adds and the waiting frontend code uses: deploy the backend first. A guess from the diff
# text, not a type check. In one repository for both, files under api/, server/, backend/ or routes/ count as backend.
# Exit 1 with findings (3 when there are none but not every file could be read). Nothing is deployed. Sourced by
# deploys; uses resolve, safe_name, default_branch_of, githost_of, SELF, die, die_usage, json.
# x-command: twin-check | does the waiting frontend use routes or fields the live backend lacks (exit 1: deploy the backend first) | deploys twin-check <web> <api> [--json]

# twin_from <web compare JSON> <api compare JSON> <same repo: true|false>
twin_from() {
  printf '%s\n%s\n' "$1" "$2" | jq -sc --argjson same "$3" '
    def code: (.filename | test("\\.([cm]?[jt]sx?|vue|svelte|astro|py|go|rb|php|kt|swift|rs|java)$"))
      and (.filename | test("(^|/)(tests?|__tests__|__mocks__|e2e|docs?)/|[._-](test|spec)\\.[a-z]+$") | not) and .status != "removed";
    def backend: .filename | test("(^|/)(api|server|backend|routes)/");
    def added: (.patch // "") | split("\n")[] | select(startswith("+")) | .[1:];
    def removed: (.patch // "") | split("\n")[] | select(startswith("-")) | .[1:];
    def keys: (scan("(?:^|[{,])\\s*(?:readonly )?([a-z][A-Za-z0-9_]{2,})\\??\\s*:(?!:)") | .[0]), (scan("[\"\u0027]([a-z][A-Za-z0-9_]{2,})[\"\u0027]\\s*:") | .[0]);
    def plain: ["data","name","type","error","errors","message","status","value","values","items","list","result","results","title","description","key","url","method","headers","body","default","string","number","boolean","children","label","text","count","params","query","where","select","include","required","optional","format","content","config","options","createdAt","updatedAt"];
    def route: capture("(^|/)(app|pages)/(?<r>api(/[^/]+)*?)(/route|/index)?\\.[cm]?[jt]sx?$")? | "/" + (.r | gsub("/\\([^)]*\\)"; ""));
    .[0] as $w | .[1] as $a
    | [$w.files[]? | select(code and (($same | not) or (backend | not)))] as $wf
    | [$a.files[]? | select(code and (($same | not) or backend))] as $af
    | ([$af[] | removed | keys] | unique) as $gone
    | (([$af[] | added | keys] | unique) - $gone - plain) as $fields
    | ([$af[] | select(.status == "added") | .filename | route]
       + [$af[] | added | scan("(?:\\.(?:get|post|put|patch|delete)|@(?:Get|Post|Put|Patch|Delete)|\\.route)\\(\\s*[\"\u0027](/[A-Za-z0-9_/:.{}-]{2,})[\"\u0027]") | .[0]]
       | unique) as $routes
    | [$wf[] | {f: (.filename | gsub("[\\x00-\\x1f\\x7f]"; "?")), t: ([added] | join("\n"))}] as $ww
    | {routes: [$routes[] as $r | ($r | gsub("(\\[[^]]*\\]|:[A-Za-z0-9_]+|\\{[^}]*\\})"; "\u0000") | split("\u0000")[0]) as $head
          # A head of "/" alone is in every file: such a route is searched as a whole path at the start of a string, and
          # not at all when it names no fixed part ("/:id").
          | ($r | split("/") | any(. != "" and (test("[:{}]") | not))) as $named
          | ($r | split("/") | map(if test("[:{}]") then "(\\$\\{[^}]*\\}|[^/\"\u0027`\\s]+)" else gsub("\\."; "\\.") end) | join("/")) as $pat
          | [$ww[] | select(if ($head | length) >= 2 then .t | contains($head)
                else $named and (.t | test("[\"\u0027`]" + $pat + "[\"\u0027`/?#]")) end) | .f] as $u
          | select($u != []) | {name: $r, files: $u}],
       fields: [$fields[] as $k | [$ww[] | select(.t | test("(\\.|\\?\\.)" + $k + "\\b|[{,]\\s*" + $k + "\\s*(,|\\}\\s*=)")) | .f] as $u
          | select($u != []) | {name: $k, files: $u}],
       unread: ([($wf + $af)[] | select(.patch == null and ((.additions // 0) > 0))] | length),
       capped: ([$w, $a] | any(((.files // []) | length) >= 300))}'
}

# twin_side <project>: "<name>\t<repo>\t<live sha>\t<branch>"
twin_side() {
  local j
  safe_name "$1"; resolve "$1"
  j="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null | jq -c --arg p "$PNAME" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')"
  [ -n "$j" ] || die "$PNAME not found"
  local repo base ref
  repo="$(jq -r '.repo // empty' <<<"$j")"; base="$(jq -r '.lastSha // empty' <<<"$j")"; ref="$(jq -r '.ref // empty' <<<"$j")"
  [ -n "$repo" ] || die "$PNAME has no known repo"
  [ -n "$base" ] || die "The live commit of $PNAME is not known, so there is nothing to compare."
  [ -n "$ref" ] || ref="$(default_branch_of "$repo")"
  [ -n "$ref" ] || die "$PNAME has no known branch"
  case "$(githost_of "$repo")" in gitlab|bitbucket) false ;; esac || die "twin-check reads GitHub compare data; GitLab and Bitbucket repos are not covered."
  printf '%s\t%s\t%s\t%s\n' "$PNAME" "$repo" "$base" "$ref"
}

x_twin_check_main() {
  local usage="Usage: deploys twin-check <web> <api> [--json]" web="" api="" s wn wr wb wref an ar ab aref wc ac same=false out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) if [ -z "$web" ]; then web="$1"; elif [ -z "$api" ]; then api="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  [ -n "$api" ] || die_usage "$usage"
  s="$(twin_side "$web")" || exit 1; IFS=$'\t' read -r wn wr wb wref <<<"$s"
  s="$(twin_side "$api")" || exit 1; IFS=$'\t' read -r an ar ab aref <<<"$s"
  wc="$(gh api --cache 5m "repos/$wr/compare/$wb...$(ref_enc "$wref")" 2>/dev/null)" || die "GitHub could not compare what is live with $wref for $wn"
  ac="$(gh api --cache 5m "repos/$ar/compare/$ab...$(ref_enc "$aref")" 2>/dev/null)" || die "GitHub could not compare what is live with $aref for $an"
  [ "$wr" != "$ar" ] || same=true
  out="$(twin_from "$wc" "$ac" "$same" | jq -c --arg w "$wn" --arg a "$an" '{web: $w, api: $a} + .')" || die "The waiting changes could not be read."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.routes | length) + (.fields | length) == 0 then "Nothing in the waiting code of \(.web) needs something new from \(.api)."
      else "\(.web) uses what only the waiting code of \(.api) adds. Deploy \(.api) first:",
        (.routes[] | "  route \(.name)  (\(.files | join(", ")))"), (.fields[] | "  field \(.name)  (\(.files | join(", ")))") end,
      (if .unread > 0 then "\(.unread) file(s) came without diff text and were not searched." else empty end),
      (if .capped then "GitHub lists 300 files at most: the rest were not searched." else empty end)' <<<"$out"
  fi
  [ "$(jq '(.routes + .fields) | length' <<<"$out")" = 0 ] || return 1
  [ "$(jq '.unread > 0 or .capped' <<<"$out")" = false ] || return 3
}
