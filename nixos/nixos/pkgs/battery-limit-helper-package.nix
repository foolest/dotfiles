# Root helper for the battery-limit toggle (pkgs/battery-limit-package.nix):
# run via pkexec (badged prompts for the admin password), so it accepts
# nothing but on/off/apply and writes 0/1 to fixed paths only. on/off
# also persist to /var/lib/battery-limit/state; apply (the boot service)
# replays that state, defaulting to on when no state file exists yet.
{ pkgs }:
pkgs.writeShellScript "battery-limit-helper" ''
  set -eu
  state_dir=/var/lib/battery-limit
  state_file=$state_dir/state
  sysfs=/sys/bus/wmi/drivers/acer-wmi-battery/health_mode
  sleep="${pkgs.coreutils}/bin/sleep"
  mkdir="${pkgs.coreutils}/bin/mkdir"
  mv="${pkgs.coreutils}/bin/mv"
  cat="${pkgs.coreutils}/bin/cat"

  apply_value() {
    value=$1
    i=0
    while [ ! -e "$sysfs" ] && [ "$i" -lt 50 ]; do
      $sleep 0.1
      i=$((i + 1))
    done
    if [ ! -e "$sysfs" ]; then
      echo "battery-limit-helper: $sysfs not found (acer-wmi-battery not loaded?)" >&2
      exit 1
    fi
    printf '%s\n' "$value" >"$sysfs"
  }

  set_state() {
    value=$1
    $mkdir -p "$state_dir"
    printf '%s\n' "$value" >"$state_file.tmp"
    $mv "$state_file.tmp" "$state_file"
    apply_value "$value"
  }

  case "''${1:-apply}" in
    on) set_state 1 ;;
    off) set_state 0 ;;
    apply)
      value=1
      if [ -r "$state_file" ]; then
        saved=$($cat "$state_file")
        case "$saved" in
          0 | 1) value=$saved ;;
        esac
      fi
      apply_value "$value"
      ;;
    *)
      echo "usage: battery-limit-helper [on|off|apply]" >&2
      exit 2
      ;;
  esac
''
