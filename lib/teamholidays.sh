# shellcheck shell=bash
# lib/teamholidays.sh — freeze {"holidays": "DE-BY", "reason"?, "tz"?} of deploy-center.json: every public holiday there is
# a freeze of that whole day. Turned into {from, to, reason, tz} spans where the file is read (last year to next year), so
# every command that knows a freeze knows these. The same as ios/App/Holidays.swift (freezeSpans). Sourced by lib/team.sh;
# needs HOLIDAYS_JQ (lib/x-holidays.sh) and now_parts (deploys).

# The year of the clock the windows read (DEPLOYS_NOW in tests).
TEAM_MONTH_YEAR=""   # set by calendar --month only; emptied here so that no variable of the shell's environment counts
team_year() {
  [ -z "$TEAM_MONTH_YEAR" ] || { echo "$TEAM_MONTH_YEAR"; return; }
  local d=""; ! declare -F now_parts >/dev/null || d="$(now_parts | awk '{print $NF}')"
  case "$d" in [0-9][0-9][0-9][0-9]-*) echo "${d%%-*}" ;; *) date -u +%Y ;; esac
}

# holiday_file($y): a team file with its holiday entries expanded. An entry that cannot be read keeps no from and to,
# which closes for good (TEAM_FREEZE_RULE): never "no freeze". `deploys team validate` says what is wrong with it.
TEAM_HOLIDAY_JQ="$HOLIDAYS_JQ"'
  def holiday_ok: (keys - ["holidays","reason","tz"]) == [] and ((has("tz") | not) or (.tz | type == "string")) and ((has("reason") | not) or (.reason | type == "string")) and (.holidays | type == "string"
    and test("^(DE(-(BW|BY|BE|BB|HB|HH|HE|MV|NI|NW|RP|SL|SN|ST|SH|TH))?|AT|CH|US)\\z"; "i"));
  def holiday_entry($y): . as $e
    | if (type != "object") or (has("holidays") | not) then .
      elif holiday_ok then ($e.holidays | ascii_upcase | split("-")) as $p
        | (range($y - ($ARGS.named.back // 1); $y + 2) as $yy | holidays($yy; $p[0]; $p[1] // "")[]
           | {from:.date, to:.date, reason:($e.reason // .name)} + (if $e.tz then {tz:$e.tz} else {} end))
      else {reason:"the holidays \($e.holidays | tostring) cannot be read"} end;
  def holiday_list($y): if type == "array" and any(.[]; type == "object" and has("holidays")) then [.[] | holiday_entry($y)]
    elif type == "object" and has("holidays") then [holiday_entry($y)] else . end;
  def holiday_file($y): if type != "object" then . else
      (if has("freeze") then .freeze |= holiday_list($y) else . end)
      | (if (.projects | type) == "object" then .projects |= with_entries(
          if (.value | type) == "object" and (.value | has("freeze")) then .value.freeze |= holiday_list($y) else . end) else . end)
    end;
'
: "$TEAM_HOLIDAY_JQ"  # read by lib/team.sh and the commands that list freezes (tells shellcheck it is used)
