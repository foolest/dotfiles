# One-off reminders: `remind` from the tofi UI (Super+Shift+J, mango.nix)
# or a terminal. Each reminder writes a paired user service/timer
# (reminder-<id>.service/.timer) under ~/.config/systemd/user and
# enables the timer; the message lives in
# ~/.local/state/remind/<id>.txt, so the units carry only the
# generated id, never the text. On-disk units (not transient
# systemd-run units, which vanish at reboot) plus Persistent=true
# mean a reminder missed because the machine was off/asleep fires
# at the next login. The service runs `remind --fire <id>`, which
# notify-sends the text and then disables/deletes its own units
# and state, so nothing accumulates.
#
# REMIND_SYSTEMCTL/REMIND_NOTIFY_SEND/REMIND_TOFI overrides exist
# for testing the built script with stubs (like tasks-due-notify).
{ pkgs }:
pkgs.writeShellApplication {
  name = "remind";
  # coreutils covers the bare rm/mv/mkdir/cat/chmod calls; the
  # named tools are also referenced by absolute store path below.
  runtimeInputs = with pkgs; [
    coreutils
    systemd
    libnotify
    tofi
  ];
  text = ''
    set -euo pipefail

    systemctl="''${REMIND_SYSTEMCTL:-${pkgs.systemd}/bin/systemctl}"
    notify_send="''${REMIND_NOTIFY_SEND:-${pkgs.libnotify}/bin/notify-send}"
    tofi="''${REMIND_TOFI:-${pkgs.tofi}/bin/tofi}"
    date_bin="${pkgs.coreutils}/bin/date"
    readlink_bin="${pkgs.coreutils}/bin/readlink"
    self_path="$("$readlink_bin" -f -- "$0")"

    config_home="''${XDG_CONFIG_HOME:-$HOME/.config}"
    state_home="''${XDG_STATE_HOME:-$HOME/.local/state}"
    unit_dir="$config_home/systemd/user"
    state_dir="$state_home/remind"

    target_epoch=""
    now=0
    reminder_id=""
    reminder_when=""
    cancelled_text=""

    shopt -s nullglob

    valid_id() {
      [[ $1 =~ ^reminder-[0-9]+-[0-9a-f]+$ ]]
    }

    cleanup_reminder() {
      local id=$1
      "$systemctl" --user disable --now "$id.timer" >/dev/null 2>&1 || true
      rm -f -- \
        "$unit_dir/$id.timer" \
        "$unit_dir/$id.service" \
        "$unit_dir/timers.target.wants/$id.timer" \
        "$state_dir/$id.txt" \
        "$state_dir/$id.when"
      "$systemctl" --user daemon-reload >/dev/null 2>&1 || true
      "$systemctl" --user reset-failed "$id.timer" "$id.service" >/dev/null 2>&1 || true
    }

    fire_reminder() {
      local id=$1
      local text=""
      if ! valid_id "$id"; then
        printf 'remind: invalid reminder id: %s\n' "$id" >&2
        return 2
      fi
      if [ -f "$state_dir/$id.txt" ]; then
        IFS= read -r text < "$state_dir/$id.txt" || true
      fi
      "$notify_send" --app-name=Reminder --urgency=normal \
        "Reminder" "$text" >/dev/null 2>&1 || true
      cleanup_reminder "$id"
    }

    # Sets target_epoch/now. Accepted specs: a duration (bare
    # number = minutes, or 90s/10m/1h30m/2d...), a clock time
    # (18:40, today or tomorrow when already past), or a datetime
    # (2026-12-20 18:40). Durations are parsed by hand: GNU date
    # would read "10m" as 10 months.
    parse_when() {
      local spec=$1
      local rest="" unit="" mult=0 num=0 seconds=0
      local hh=0 mm=0 ss=0 day="" date_part="" formatted="" expected=""
      target_epoch=""
      now=$("$date_bin" +%s)

      if [[ $spec =~ ^[0-9]+$ ]]; then
        target_epoch=$((now + 10#$spec * 60))
        return 0
      fi

      if [[ $spec =~ ^([0-9]{1,2}):([0-9]{2})(:([0-9]{2}))?$ ]]; then
        hh=$((10#''${BASH_REMATCH[1]}))
        mm=$((10#''${BASH_REMATCH[2]}))
        ss=$((10#''${BASH_REMATCH[4]:-0}))
        if ((hh > 23 || mm > 59 || ss > 59)); then
          return 1
        fi
        day=$("$date_bin" +%F)
        target_epoch=$("$date_bin" -d "$day $hh:$mm:$ss" +%s) || return 1
        if ((target_epoch <= now)); then
          day=$("$date_bin" -d tomorrow +%F)
          target_epoch=$("$date_bin" -d "$day $hh:$mm:$ss" +%s) || return 1
        fi
        return 0
      fi

      if [[ $spec =~ ^([0-9]{4}-[0-9]{2}-[0-9]{2})[[:space:]T]([0-9]{1,2}):([0-9]{2})(:([0-9]{2}))?$ ]]; then
        date_part=''${BASH_REMATCH[1]}
        hh=$((10#''${BASH_REMATCH[2]}))
        mm=$((10#''${BASH_REMATCH[3]}))
        ss=$((10#''${BASH_REMATCH[5]:-0}))
        if ((hh > 23 || mm > 59 || ss > 59)); then
          return 1
        fi
        target_epoch=$("$date_bin" -d "$date_part $hh:$mm:$ss" +%s) || return 1
        formatted=$("$date_bin" -d "@$target_epoch" '+%F %T') || return 1
        expected=$(printf '%s %02d:%02d:%02d' "$date_part" "$hh" "$mm" "$ss")
        [ "$formatted" = "$expected" ] || return 1
        return 0
      fi

      if [[ $spec =~ ^[0-9] ]]; then
        rest=$spec
        while [[ $rest =~ ^([0-9]+)([A-Za-z]+)(.*)$ ]]; do
          num=$((10#''${BASH_REMATCH[1]}))
          unit=''${BASH_REMATCH[2],,}
          rest=''${BASH_REMATCH[3]}
          case "$unit" in
            s | sec | secs | second | seconds) mult=1 ;;
            m | min | mins | minute | minutes) mult=60 ;;
            h | hr | hrs | hour | hours) mult=3600 ;;
            d | day | days) mult=86400 ;;
            *) return 1 ;;
          esac
          seconds=$((seconds + num * mult))
        done
        [ -z "$rest" ] || return 1
        [ "$seconds" -gt 0 ] || return 1
        target_epoch=$((now + seconds))
        return 0
      fi

      return 1
    }

    create_reminder() {
      local spec=$1
      local text=$2
      local id="" on_calendar=""
      parse_when "$spec" || return 1
      if ((target_epoch <= now)); then
        printf 'remind: %s is not in the future\n' "$spec" >&2
        return 1
      fi
      mkdir -p -- "$unit_dir" "$state_dir" || return 1
      chmod 700 "$state_dir" || true
      while :; do
        id="reminder-$("$date_bin" +%s)-$(printf '%s%04x' "$$" "$RANDOM")"
        [ ! -e "$state_dir/$id.txt" ] && break
      done
      on_calendar=$("$date_bin" -d "@$target_epoch" '+%Y-%m-%d %H:%M:%S') || return 1
      {
        printf '%s\n' "[Unit]" "Description=Reminder $id" "" "[Service]" \
          "Type=oneshot" "ExecStart=$self_path --fire $id"
      } > "$unit_dir/$id.service.tmp.$$"
      {
        printf '%s\n' "[Unit]" "Description=Reminder $id" "" "[Timer]" \
          "Unit=$id.service" "OnCalendar=$on_calendar" \
          "Persistent=true" "AccuracySec=1s" "" "[Install]" "WantedBy=timers.target"
      } > "$unit_dir/$id.timer.tmp.$$"
      (umask 077; printf '%s\n' "$text" > "$state_dir/$id.txt")
      printf '%s\n' "$on_calendar" > "$state_dir/$id.when"
      mv -- "$unit_dir/$id.service.tmp.$$" "$unit_dir/$id.service"
      mv -- "$unit_dir/$id.timer.tmp.$$" "$unit_dir/$id.timer"
      if ! "$systemctl" --user daemon-reload >/dev/null 2>&1; then
        cleanup_reminder "$id"
        return 1
      fi
      if ! "$systemctl" --user enable --now "$id.timer" >/dev/null 2>&1; then
        cleanup_reminder "$id"
        return 1
      fi
      reminder_id=$id
      reminder_when=$on_calendar
    }

    # Tab-separated lines: id, scheduled time, text.
    list_reminders() {
      local found=0
      local file="" id="" when="" text=""
      for file in "$state_dir"/reminder-*.txt; do
        id=''${file##*/}
        id=''${id%.txt}
        valid_id "$id" || continue
        when=""
        text=""
        if [ -f "$state_dir/$id.when" ]; then
          IFS= read -r when < "$state_dir/$id.when" || true
        fi
        IFS= read -r text < "$file" || true
        printf '%s\t%s\t%s\n' "$id" "$when" "$text"
        found=1
      done
      [ "$found" = 1 ]
    }

    cancel_reminder() {
      local id=$1
      id=''${id%.timer}
      id=''${id%.service}
      cancelled_text=""
      if ! valid_id "$id"; then
        printf 'remind: invalid reminder id: %s\n' "$id" >&2
        return 2
      fi
      if [ ! -f "$state_dir/$id.txt" ] && [ ! -f "$unit_dir/$id.timer" ]; then
        printf 'remind: unknown reminder: %s\n' "$id" >&2
        return 1
      fi
      if [ -f "$state_dir/$id.txt" ]; then
        IFS= read -r cancelled_text < "$state_dir/$id.txt" || true
      fi
      cleanup_reminder "$id"
    }

    notify_reminder() {
      "$notify_send" --app-name=Reminder --urgency=normal \
        "$1" "$2" >/dev/null 2>&1 || true
    }

    ui_list() {
      local entries="" lines="" choice="" id="" when="" text=""
      if ! entries=$(list_reminders); then
        notify_reminder "Reminder" "No reminders set."
        return 0
      fi
      while IFS=$'\t' read -r id when text; do
        lines+="$when  $text"$'\t'"$id"$'\n'
      done <<< "$entries"
      if ! choice=$(printf '%s' "$lines" \
        | "$tofi" --prompt-text 'cancel reminder: ' --fuzzy-match=true); then
        return 0
      fi
      id=''${choice##*$'\t'}
      [ -n "$id" ] || return 0
      if cancel_reminder "$id"; then
        notify_reminder "Reminder cancelled" "$cancelled_text"
      else
        notify_reminder "Reminder" "Could not cancel that reminder."
      fi
    }

    ui_reminder() {
      local input="" when="" text="" rest="" display=""
      if ! input=$("$tofi" \
        --prompt-text 'remind: ' \
        --require-match=false </dev/null); then
        return 0
      fi
      [ -n "$input" ] || return 0
      read -r when rest <<< "$input" || return 0
      if [ "$when" = list ] || [ "$when" = cancel ]; then
        ui_list
        return 0
      fi
      text=$rest
      if [ -z "$text" ]; then
        if ! text=$("$tofi" --prompt-text 'reminder text: ' \
          --require-match=false </dev/null); then
          return 0
        fi
        [ -n "$text" ] || return 0
      fi
      if ! create_reminder "$when" "$text"; then
        notify_reminder "Invalid reminder" \
          "Could not parse '$when' - try 10m, 1h30m or 18:40, followed by text."
        return 0
      fi
      display=$("$date_bin" -d "@$target_epoch" '+%a %d/%m %H:%M')
      notify_reminder "Reminder set for $display" "$text"
    }

    usage() {
      printf '%s\n' \
        'usage: remind [...]' \
        '  remind                  open the tofi prompt (Super+Shift+J)' \
        '  remind 10m "text"       in 10 minutes (bare number = minutes)' \
        '  remind 1h30m "text"     in 1 hour 30 minutes' \
        '  remind 18:40 "text"     today at 18:40 (tomorrow if already past)' \
        '  remind 2027-01-01 09:00 "text"' \
        '  remind --list' \
        '  remind --cancel <id>' \
        '  remind --help'
    }

    if [ $# -eq 0 ]; then
      ui_reminder
      exit $?
    fi

    case $1 in
      -h | --help)
        usage
        ;;
      --ui)
        ui_reminder
        ;;
      --list)
        if ! list_reminders; then
          printf 'No reminders.\n'
        fi
        ;;
      --fire)
        if [ $# -ne 2 ]; then
          usage >&2
          exit 2
        fi
        fire_reminder "$2"
        ;;
      --cancel)
        if [ $# -ne 2 ]; then
          usage >&2
          exit 2
        fi
        if cancel_reminder "$2"; then
          printf 'Cancelled reminder: %s\n' "$cancelled_text"
        else
          exit 1
        fi
        ;;
      *)
        if [ $# -lt 2 ]; then
          usage >&2
          exit 2
        fi
        when=$1
        shift
        text="$*"
        if create_reminder "$when" "$text"; then
          printf 'Reminder %s at %s: %s\n' \
            "$reminder_id" "$reminder_when" "$text"
        else
          exit 1
        fi
        ;;
    esac
  '';
}
