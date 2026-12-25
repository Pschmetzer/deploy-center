# shellcheck shell=bash
# lib/x-holidays.sh — `deploys holidays`: the public holidays of a year, computed here (no file from the net, no network):
# Germany with each Land, Austria, Switzerland (the days most cantons keep) and the United States (federal days, on their
# own date; --observed adds the Friday or Monday of a weekend date). For planning a freeze or the days a daily deploy skips:
#
#   deploys holidays [<year>] [--country DE|AT|CH|US] [--region <Land>] [--upcoming] [--dates] [--observed] [--json]
#   deploys schedule skip $(deploys holidays --region BY --upcoming --dates)
#
# --region: the German Land (BW BY BE BB HB HH HE MV NI NW RP SL SN ST SH TH). BY counts Assumption Day (15 August),
# which Bavaria keeps in most, not all, of its towns. --upcoming: only today and later. --dates: one date a line.
# The same rules as ios/App/Holidays.swift; both are tested against ios/Tests/fixtures/holidays/cases.json.
# Sourced by deploys; uses die, die_usage, json.
# x-command: holidays | the public holidays of a year (DE with each Land, AT, CH, US), computed offline, for freezes and skipped deploy days | deploys holidays [<year>] [--country DE|AT|CH|US] [--region <Land>] [--upcoming] [--dates] [--observed] [--json]

HOLIDAYS_REGIONS="BW BY BE BB HB HH HE MV NI NW RP SL SN ST SH TH"

# The jq definition: holidays($y; $country; $region) -> [{date, id, name, de}] sorted by date.
HOLIDAYS_JQ='
  def idiv($a; $b): ($a / $b | floor);
  def day($y; $m; $d): [$y, $m - 1, $d, 12, 0, 0, 0, 0] | mktime;
  def iso: strftime("%Y-%m-%d");
  def wday: gmtime | .[6];                       # 0 Sunday … 6 Saturday
  def easter($y):                                 # anonymous Gregorian algorithm (Meeus/Jones/Butcher)
    ($y % 19) as $a | idiv($y; 100) as $b | ($y % 100) as $c | idiv($b; 4) as $d | ($b % 4) as $e
    | idiv($b + 8; 25) as $f | idiv($b - $f + 1; 3) as $g | ((19 * $a + $b - $d - $g + 15) % 30) as $h
    | idiv($c; 4) as $i | ($c % 4) as $k | ((32 + 2 * $e + 2 * $i - $h - $k) % 7) as $l
    | idiv($a + 11 * $h + 22 * $l; 451) as $m
    | day($y; idiv($h + $l - 7 * $m + 114; 31); (($h + $l - 7 * $m + 114) % 31) + 1);
  def plus($n): . + $n * 86400;
  def nth($y; $mo; $wd; $n): day($y; $mo; 1) | . as $first | ((($wd - ($first | wday)) % 7 + 7) % 7) as $off | $first | plus($off + 7 * ($n - 1));
  def lastwd($y; $mo; $wd): (if $mo == 12 then day($y; 12; 31) else day($y; $mo + 1; 1) | plus(-1) end) as $l
    | $l | plus(-(((($l | wday) - $wd) % 7 + 7) % 7));
  def names: {
    "new-year":["New Year'"'"'s Day","Neujahr"], "epiphany":["Epiphany","Heilige Drei Könige"], "womens-day":["International Women'"'"'s Day","Internationaler Frauentag"],
    "good-friday":["Good Friday","Karfreitag"], "easter-sunday":["Easter Sunday","Ostersonntag"], "easter-monday":["Easter Monday","Ostermontag"],
    "labour-day":["Labour Day","Tag der Arbeit"], "ascension":["Ascension Day","Christi Himmelfahrt"], "whit-sunday":["Whit Sunday","Pfingstsonntag"],
    "whit-monday":["Whit Monday","Pfingstmontag"], "corpus-christi":["Corpus Christi","Fronleichnam"], "assumption":["Assumption Day","Mariä Himmelfahrt"],
    "childrens-day":["World Children'"'"'s Day","Weltkindertag"], "german-unity":["Day of German Unity","Tag der Deutschen Einheit"],
    "reformation":["Reformation Day","Reformationstag"], "all-saints":["All Saints'"'"' Day","Allerheiligen"], "repentance":["Day of Repentance and Prayer","Buß- und Bettag"],
    "christmas":["Christmas Day","1. Weihnachtstag"], "st-stephen":["St Stephen'"'"'s Day","2. Weihnachtstag"],
    "national-day-at":["Austrian National Day","Nationalfeiertag"], "immaculate-conception":["Immaculate Conception","Mariä Empfängnis"],
    "national-day-ch":["Swiss National Day","Bundesfeier"],
    "mlk-day":["Martin Luther King Jr. Day","Martin Luther King Jr. Day"], "presidents-day":["Presidents'"'"' Day","Presidents'"'"' Day"],
    "memorial-day":["Memorial Day","Memorial Day"], "juneteenth":["Juneteenth","Juneteenth"], "independence-day":["Independence Day","Unabhängigkeitstag"],
    "labor-day-us":["Labor Day","Labor Day"], "columbus-day":["Columbus Day","Columbus Day"], "veterans-day":["Veterans Day","Veterans Day"],
    "thanksgiving":["Thanksgiving","Thanksgiving"] };
  def holidays($y; $c; $r):
    easter($y) as $E
    | (if $c == "DE" then
        [ ["new-year", day($y;1;1)], ["good-friday", ($E | plus(-2))], ["easter-monday", ($E | plus(1))], ["labour-day", day($y;5;1)],
          ["ascension", ($E | plus(39))], ["whit-monday", ($E | plus(50))], ["german-unity", day($y;10;3)], ["christmas", day($y;12;25)],
          ["st-stephen", day($y;12;26)],
          (if ["BW","BY","ST"] | index($r) then ["epiphany", day($y;1;6)] else empty end),
          (if ["BW","BY","HE","NW","RP","SL"] | index($r) then ["corpus-christi", ($E | plus(60))] else empty end),
          (if ["BY","SL"] | index($r) then ["assumption", day($y;8;15)] else empty end),
          (if ["BW","BY","NW","RP","SL"] | index($r) then ["all-saints", day($y;11;1)] else empty end),
          (if ["BB","HB","HH","MV","NI","SN","ST","SH","TH"] | index($r) then ["reformation", day($y;10;31)] else empty end),
          (if $r == "BB" then ["easter-sunday", $E], ["whit-sunday", ($E | plus(49))] else empty end),
          (if ["BE","MV"] | index($r) then ["womens-day", day($y;3;8)] else empty end),
          (if $r == "TH" then ["childrens-day", day($y;9;20)] else empty end),
          (if $r == "SN" then (day($y;11;22) as $d | ["repentance", ($d | plus(-(((($d | wday) - 3) % 7 + 7) % 7)))]) else empty end) ]
      elif $c == "AT" then
        [ ["new-year", day($y;1;1)], ["epiphany", day($y;1;6)], ["easter-monday", ($E | plus(1))], ["labour-day", day($y;5;1)],
          ["ascension", ($E | plus(39))], ["whit-monday", ($E | plus(50))], ["corpus-christi", ($E | plus(60))], ["assumption", day($y;8;15)],
          ["national-day-at", day($y;10;26)], ["all-saints", day($y;11;1)], ["immaculate-conception", day($y;12;8)],
          ["christmas", day($y;12;25)], ["st-stephen", day($y;12;26)] ]
      elif $c == "CH" then
        [ ["new-year", day($y;1;1)], ["good-friday", ($E | plus(-2))], ["easter-monday", ($E | plus(1))], ["ascension", ($E | plus(39))],
          ["whit-monday", ($E | plus(50))], ["national-day-ch", day($y;8;1)], ["christmas", day($y;12;25)], ["st-stephen", day($y;12;26)] ]
      elif $c == "US" then
        [ ["new-year", day($y;1;1)], ["mlk-day", nth($y;1;1;3)], ["presidents-day", nth($y;2;1;3)], ["memorial-day", lastwd($y;5;1)],
          ["juneteenth", day($y;6;19)], ["independence-day", day($y;7;4)], ["labor-day-us", nth($y;9;1;1)], ["columbus-day", nth($y;10;1;2)],
          ["veterans-day", day($y;11;11)], ["thanksgiving", nth($y;11;4;4)], ["christmas", day($y;12;25)] ]
      else [] end)
    | map({date:(.[1] | iso), id:.[0], name:names[.[0]][0], de:names[.[0]][1], weekday:(.[1] | strftime("%a"))}) | sort_by(.date, .id);
  def observed($y):                              # US: a fixed date on a weekend is observed on Friday or Monday
    [ (holidays($y; "US"; "")[]), (holidays($y + 1; "US"; "")[] | select(.id == "new-year"))
      | select(.id as $i | ["new-year","juneteenth","independence-day","veterans-day","christmas"] | index($i))
      | (.date | strptime("%Y-%m-%d") | mktime + 43200) as $t
      | (($t | wday) as $w | if $w == 6 then -1 elif $w == 0 then 1 else empty end) as $n
      | ($t | plus($n)) as $o | select($o | iso | startswith("\($y)-"))
      | .date = ($o | iso) | .weekday = ($o | strftime("%a")) | .name += " (observed)" | .de += " (Ersatztag)" ];'

# "freeze": {"holidays": "DE-BY"} of deploy-center.json (docs/TEAM.md), jq, needs HOLIDAYS_JQ: one freeze entry gives one
# entry {from, to, reason} per holiday (days next to each other joined) between $first and $last (YYYY-MM-DD). An entry
# without "holidays" stays as it is. A code that is not understood, or one next to from or to, becomes a freeze with no
# start and no end: closed until the file is fixed. The same rules as TeamRules.holidayFreezes of the iPhone app; both are
# tested against ios/Tests/fixtures/team/holiday-freeze-cases.json.
HOLIDAY_FREEZE_JQ='
  def holiday_code: type == "string" and test("^(DE(-(BW|BY|BE|BB|HB|HH|HE|MV|NI|NW|RP|SL|SN|ST|SH|TH))?|AT|CH|US)$");
  def holiday_freeze($first; $last):
    if has("holidays") | not then .
    elif (.holidays | holiday_code) and (has("from") or has("to") | not) then
      . as $f | ($f.holidays | split("-")) as $c
      | reduce (range($first[0:4] | tonumber; ($last[0:4] | tonumber) + 1) as $y
                | holidays($y; $c[0]; $c[1] // "")[] | select(.date >= $first and .date <= $last)) as $d
          ([]; if length > 0 and (.[-1].to + "T12:00:00Z" | fromdateiso8601 + 86400 | strftime("%Y-%m-%d")) == $d.date
               then .[-1].to = $d.date | .[-1].names += [$d.name]
               else . + [{from:$d.date, to:$d.date, names:[$d.name]}] end)
      | .[] | ($f | del(.holidays)) + {from:.from, to:.to,
          reason:((.names | join(", ")) as $n | if $f.reason then "\($f.reason): \($n)" else $n end)}
    else del(.from, .to) + {reason:"holidays not understood: \(.holidays | tostring)"} end;
  def days_from($now; $n): $now + $n * 86400 | strftime("%Y-%m-%d");'

x_holidays_main() {
  local year="" country=DE region="" upcoming="" dates="" observed="" r today
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --country) [ "$#" -gt 1 ] || die_usage "$1 takes a value"; country="$(printf '%s' "${2:-}" | tr '[:lower:]' '[:upper:]')"; shift ;;
      --region) [ "$#" -gt 1 ] || die_usage "$1 takes a value"; region="$(printf '%s' "${2:-}" | tr '[:lower:]' '[:upper:]')"; shift ;;
      --upcoming) upcoming=1 ;;
      --dates) dates=1 ;;
      --observed) observed=1 ;;
      [0-9][0-9][0-9][0-9]) year="$1" ;;
      *) die_usage "Usage: deploys holidays [<year>] [--country DE|AT|CH|US] [--region <Land>] [--upcoming] [--dates] [--observed] [--json]" ;;
    esac
    shift
  done
  case "$country" in DE|AT|CH|US) ;; *) die_usage "--country is one of DE, AT, CH, US" ;; esac
  if [ -n "$region" ]; then
    [ "$country" = DE ] || die_usage "--region is a German Land (with --country DE)"
    case " $HOLIDAYS_REGIONS " in *" $region "*) ;; *) die_usage "--region is one of: $HOLIDAYS_REGIONS" ;; esac
  fi
  [ -z "$observed" ] || [ "$country" = US ] || die_usage "--observed is for --country US"
  today="$(date -u +%Y-%m-%d)"
  [ -n "$year" ] || year="${today%%-*}"
  [ "$year" -ge 1900 ] && [ "$year" -le 2199 ] || die_usage "the year is between 1900 and 2199"
  # --upcoming without a year: the rest of this year and the next, so a list in December is not empty.
  r="$(jq -nc --argjson y "$year" --arg c "$country" --arg r "$region" --arg t "$today" --arg up "$upcoming" --arg obs "$observed" \
    "$HOLIDAYS_JQ"'(holidays($y; $c; $r) + (if $up == "1" then holidays($y + 1; $c; $r) else [] end))
      | if $obs == "1" then . + observed($y) + (if $up == "1" then observed($y + 1) else [] end) | sort_by(.date, .id) else . end
      | if $up == "1" then map(select(.date >= $t)) else . end
      | {year:$y, country:$c, region:(if $r == "" then null else $r end), days:.}')" || die "the holidays could not be computed"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"
  elif [ -n "$dates" ]; then jq -r '.days[].date' <<<"$r"
  else
    jq -r '"Public holidays \(.country)\(if .region then "-" + .region else "" end), \(.year)\(if (.days | length) > 0 and (.days[-1].date[0:4] | tonumber) > .year then "–\(.year + 1)" else "" end):",
      (if .days == [] then "  none" else (.days[] | "  \(.date) \(.weekday)  \(.name)\(if .de != .name then " (\(.de))" else "" end)") end)' <<<"$r"
  fi
}
