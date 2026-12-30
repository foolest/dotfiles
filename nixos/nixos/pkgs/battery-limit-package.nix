# Battery-limit toggle for the tofi power menu: Acer health mode on
# (charging stops at ~80%) or off (charging to 100%).
#
# The health_mode sysfs file is root-writable only, so the actual write
# goes through pkgs/battery-limit-helper-package.nix via pkexec, which
# prompts for the admin password through badged (the polkit agent). The
# helper persists the choice, so it survives reboots; this script only
# picks the target value and reports the outcome by notification.
{ pkgs }:
let
  helper = import ./battery-limit-helper-package.nix { inherit pkgs; };
in
pkgs.writeShellScript "battery-limit" ''
  set -eu
  sysfs=/sys/bus/wmi/drivers/acer-wmi-battery/health_mode
  # Setuid wrapper from security.polkit.enablePkexecWrapper; the store
  # pkexec itself is not setuid and cannot do the privilege transition.
  pkexec=/run/wrappers/bin/pkexec
  notify_send="${pkgs.libnotify}/bin/notify-send"
  cat="${pkgs.coreutils}/bin/cat"

  notify() {
    "$notify_send" --app-name=Battery "$1" "$2" >/dev/null 2>&1 || true
  }

  unavailable() {
    echo "battery-limit: Acer health mode unavailable ($sysfs)" >&2
    notify "Battery limit unavailable" "acer-wmi-battery driver not loaded?"
    exit 1
  }

  case "''${1:-toggle}" in
    on | off | toggle)
      # Serialise concurrent toggles, like caffeine/airplane: without
      # the lock, two racing check-then-act sequences can end in a
      # state neither invocation intended.
      if [ -n "''${XDG_RUNTIME_DIR:-}" ]; then
        exec 9>"$XDG_RUNTIME_DIR/battery-limit-toggle.lock"
        ${pkgs.util-linux}/bin/flock 9
      fi
      [ -r "$sysfs" ] || unavailable
      current=$($cat "$sysfs")
      case "''${1:-toggle}" in
        on) target=1 ;;
        off) target=0 ;;
        toggle)
          case "$current" in
            0) target=1 ;;
            1) target=0 ;;
            *) unavailable ;;
          esac
          ;;
      esac
      if [ "$target" = 1 ]; then
        action=on
      else
        action=off
      fi
      rc=0
      $pkexec ${helper} "$action" || rc=1
      if [ "$rc" -eq 0 ] && [ "$($cat "$sysfs")" != "$target" ]; then
        rc=1
      fi
      if [ "$rc" -eq 0 ]; then
        if [ "$target" = 1 ]; then
          notify "Battery limit on" "Charging stops at ~80%"
        else
          notify "Battery limit off" "Charging to 100%"
        fi
      else
        notify "Could not change battery limit" "Health mode left at $current"
      fi
      exit "$rc"
      ;;
    *)
      echo "usage: battery-limit [toggle|on|off]" >&2
      exit 2
      ;;
  esac
''
