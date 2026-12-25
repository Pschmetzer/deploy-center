# shellcheck shell=bash
# lib/x-systemd.sh — the scheduled jobs (schedule, guard, autofix, nightly ...) as systemd user timers on Linux.
#
# job_on (deploys) writes a launchd job file and calls launchctl. Here `launchctl` is a function that does with systemd what
# those calls mean: bootstrap makes a service and a timer from the job file and starts the timer, bootout stops and removes
# them, print says whether the timer runs. So every command that knows launchd (on, off, status, jobs) works unchanged.
#
# Only when asked for: DEPLOYS_SYSTEMD=1 at the first `... schedule on`; after that a timer that is there is enough. Without
# it the cron line is printed as before. Never where a real launchctl exists. The units are in ~/.config/systemd/user and run
# while you are logged in; on a server `loginctl enable-linger` keeps them running.
# Sourced by deploys; uses DEPLOYS_LAUNCH_DIR, die_usage, json.
# x-command: timers | the scheduled jobs that run as systemd timers on Linux, and when each runs next | deploys timers [--json]

sysd_dir() { echo "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"; }
sysd_any() { local f; for f in "$(sysd_dir)"/app.deploycenter.*.timer; do [ -f "$f" ] && return 0; done; return 1; }
sysd_wanted() {
  [ "$(type -t launchctl 2>/dev/null)" != file ] && command -v systemctl >/dev/null 2>&1 && { [ "${DEPLOYS_SYSTEMD:-}" = 1 ] || sysd_any; }
}

# sysd_units <job file> <label>: writes <label>.service and <label>.timer. Fails for a job without a time (a server that is
# kept alive): that is no timer.
sysd_units() {
  perl -e '
    use strict; my ($plist, $label, $dir) = @ARGV; local $/; open(my $i, "<", $plist) or exit 1; my $x = <$i>;
    sub un { my $s = shift; $s =~ s/&lt;/</g; $s =~ s/&gt;/>/g; $s =~ s/&quot;/"/g; $s =~ s/&amp;/&/g; $s }
    # One word of a unit file: quoted, with \ " % (and $ in a command) escaped. A line break cannot be in one.
    sub word { my ($s, $cmd) = @_; exit 1 if $s =~ /[\n\r]/; $s =~ s/([\\"])/\\$1/g; $s =~ s/%/%%/g; $s =~ s/\$/\$\$/g if $cmd; "\"$s\"" }
    my @args; if ($x =~ m{<key>ProgramArguments</key>\s*<array>(.*?)</array>}s) { my $a = $1; @args = map { un($_) } $a =~ m{<string>(.*?)</string>}gs }
    exit 1 unless @args;
    my @env; if ($x =~ m{<key>EnvironmentVariables</key>\s*<dict>(.*?)</dict>}s) { my $e = $1; my @p = $e =~ m{<key>(.*?)</key>\s*<string>(.*?)</string>}gs; while (@p) { my $k = shift @p; my $v = shift @p; push @env, un($k) . "=" . un($v) } }
    my @t;
    if ($x =~ m{<key>StartInterval</key>\s*<integer>(\d+)</integer>}) {
      my $n = $1; my $first = $x =~ m{<key>RunAtLoad</key>\s*<true/>} ? 5 : $n; @t = ("OnActiveSec=$first", "OnUnitActiveSec=$n");
    } elsif ($x =~ m{<key>StartCalendarInterval</key>(.*)}s) {
      my $c = $1; my @wd = $c =~ m{<key>Weekday</key>\s*<integer>(\d)</integer>}g;
      my ($h, $m) = $c =~ m{<key>Hour</key>\s*<integer>(\d+)</integer>\s*<key>Minute</key>\s*<integer>(\d+)</integer>}; exit 1 unless defined $m;
      my @n = qw(Sun Mon Tue Wed Thu Fri Sat Sun);
      @t = (sprintf("OnCalendar=%s*-*-* %02d:%02d:00", @wd ? join(",", map { $n[$_] } @wd) . " " : "", $h, $m), "AccuracySec=1s");
    } else { exit 1 }
    my ($log) = $x =~ m{<key>StandardOutPath</key>\s*<string>(.*?)</string>}s; $log = defined $log ? un($log) : ""; exit 1 if $log =~ /[\n\r]/; $log =~ s/%/%%/g;
    umask 077;
    open(my $s, ">", "$dir/$label.service") or exit 1;
    print $s "# Written by deploys; deploys timers lists it.\n[Unit]\nDescription=Deploy Center: $label\n\n[Service]\nType=oneshot\n",
      (map { "Environment=" . word($_, 0) . "\n" } @env), "ExecStart=", join(" ", map { word($_, 1) } @args), "\n",
      ($log ne "" ? "StandardOutput=append:$log\nStandardError=append:$log\n" : ""),
      ($x =~ m{<string>Background</string>} ? "Nice=10\nIOSchedulingClass=idle\n" : "");
    close($s) or exit 1;
    open(my $o, ">", "$dir/$label.timer") or exit 1;
    print $o "# Written by deploys.\n[Unit]\nDescription=Deploy Center: $label\n\n[Timer]\n", (map { "$_\n" } @t), "\n[Install]\nWantedBy=timers.target\n";
    close($o) or exit 1;' "$1" "$2" "$(sysd_dir)"
}
# sysd_forget <label>: its two unit files go (the label is checked by the caller to start with app.deploycenter.).
sysd_forget() { local d; d="$(sysd_dir)"; rm -f "${d:?}/${1:?}.timer" "${d:?}/${1:?}.service"; }

# sysd_state <label>: what systemd says of its timer: active, inactive, failed ... Nothing when it cannot be asked.
sysd_state() { local s; s="$(systemctl --user is-active "$1.timer" 2>/dev/null | head -n 1)" || true; [ -n "$s" ] || return 0; echo "$s"; }

sysd_launchctl() {  # the launchctl calls of job_on, job_off and the status commands
  local verb="${1:-}" last="" a label d st; d="$(sysd_dir)"
  for a in "$@"; do last="$a"; done
  label="${last##*/}"; label="${label%.plist}"
  [ "$verb" != list ] || return 0   # no process here is a launchd job
  case "$label" in app.deploycenter.*[!A-Za-z0-9._-]*) return 1 ;; app.deploycenter.?*) ;; *) return 1 ;; esac
  case "$verb" in
    bootstrap)
      mkdir -p "$d" "$HOME/Library/Logs" && sysd_units "$last" "$label" && systemctl --user daemon-reload \
        && systemctl --user enable --now "$label.timer" >/dev/null 2>&1 \
        || { sysd_forget "$label"; echo "systemd did not take $label (systemctl --user status says why)" >&2; return 1; }
      if command -v loginctl >/dev/null 2>&1 && [ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" = no ]; then
        echo "Runs while you are logged in. On a server, so that it runs without you: loginctl enable-linger" >&2
      fi ;;
    bootout)
      if ! systemctl --user disable --now "$label.timer" >/dev/null 2>&1; then
        # Not stopped, or nobody knows: the unit files stay, or a running timer would have nothing left to be stopped by.
        case "$(sysd_state "$label")" in inactive|failed|unknown) ;; *) return 1 ;; esac
      fi
      sysd_forget "$label"; systemctl --user daemon-reload >/dev/null 2>&1 || true ;;
    print)
      # systemd is asked even when the file is gone. When it cannot be asked, a timer that has its file counts as there.
      st="$(sysd_state "$label")"
      case "$st" in active|activating|reloading|deactivating) ;; "") [ -f "$d/$label.timer" ] || return 1 ;; *) return 1 ;; esac
      echo "$label"; a="$(systemctl --user show "$label.service" -p ExecMainStatus --value 2>/dev/null)" || a=""
      [ -z "$a" ] || printf '\tlast exit code = %s\n' "$a" ;;
    kickstart) systemctl --user start --no-block "$label.service" ;;
    *) return 1 ;;
  esac
}
if sysd_wanted; then
  launchctl() { sysd_launchctl "$@"; }
  # The job files stay beside the units (systemd reads only its own endings).
  : "${DEPLOYS_LAUNCH_DIR:=$(sysd_dir)}"
fi

x_timers_main() {
  [ $# = 0 ] || die_usage "Usage: deploys timers [--json]"
  local f l rows="" n e
  for f in "$(sysd_dir)"/app.deploycenter.*.timer; do
    [ -f "$f" ] || continue
    l="$(basename "$f" .timer)"
    n="$(systemctl --user show "$l.timer" -p NextElapseUSecRealtime --value 2>/dev/null)" || n=""
    e=false; ! systemctl --user is-active --quiet "$l.timer" 2>/dev/null || e=true
    rows="$rows$l|$e|$(sed -n 's/^OnCalendar=//p; s/^OnUnitActiveSec=\(.*\)/every \1 s/p' "$f" | head -n 1)|$n"$'\n'
  done
  if [ "${json:-0}" = 1 ]; then
    printf '%s' "$rows" | jq -R 'split("|") | {label:.[0], active:(.[1] == "true"), when:.[2], next:(if (.[3] // "") == "" then null else .[3] end)}' | jq -s .
  elif [ -z "$rows" ]; then echo "No job runs as a systemd timer. To install one instead of a cron line: DEPLOYS_SYSTEMD=1 deploys schedule daily 09:00"
  else printf '%s' "$rows" | awk -F '|' '{ printf "%-36s %-8s %-22s %s\n", $1, ($2 == "true" ? "on" : "stopped"), $3, $4 }'; fi
}
