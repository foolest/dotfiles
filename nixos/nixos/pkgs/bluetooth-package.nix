# Bluetooth status script: report mangobar state and watch BlueZ for
# changes.
#
# --bar-status prints nothing while the adapter is off (mangobar then
# shows no entry, same contract as custom/caffeine), the Bluetooth icon
# (U+F00AF, nf-md-bluetooth) only while it is on with nothing connected,
# and the icon plus the connected devices' names once something
# connects.
#
# --watch (the bluetooth-bar user service) blocks on dbus-monitor's
# PropertiesChanged signals from org.bluez and signals mangobar
# (SIGRTMIN+11, see signal_bar) whenever Powered, Connected or Alias
# changes, so the indicator refreshes against the settled state with
# no polling. The match rule is scoped to BlueZ property changes; only
# those three keys re-run --bar-status (e.g. RSSI updates from a scan
# are ignored).
{ pkgs }:
pkgs.writeShellScript "bluetooth-status" ''
  set -euo pipefail
  bluetoothctl="${pkgs.bluez}/bin/bluetoothctl"
  # Must match "signal" in mangobar.nix (custom/bluetooth).
  bar_signal=11

  signal_bar() {
    # Same mangobar lookup as in caffeine-package.nix: scan /proc for an
    # exe whose basename is exactly "mangobar" or ".mangobar-wrapped".
    for exe in /proc/[0-9]*/exe; do
      target=$(${pkgs.coreutils}/bin/readlink "$exe" 2>/dev/null) || continue
      case "$target" in
        */mangobar | */.mangobar-wrapped)
          pid=''${exe#/proc/}
          pid=''${pid%/exe}
          kill -RTMIN+$bar_signal "$pid" 2>/dev/null || true
          ;;
      esac
    done
  }

  bar_status() {
    "$bluetoothctl" show 2>/dev/null | grep -q 'Powered: yes' || return 0
    names=""
    for addr in $("$bluetoothctl" devices Connected 2>/dev/null \
      | ${pkgs.gawk}/bin/awk '{ print $2 }'); do
      # Alias wins over Name, matching what bluetoothctl itself shows.
      name=$("$bluetoothctl" info "$addr" 2>/dev/null \
        | ${pkgs.gawk}/bin/awk '
          /^\tAlias: / { alias = substr($0, 9) }
          /^\tName: / { name = substr($0, 8) }
          END { print alias != "" ? alias : name }')
      [ -n "$name" ] || name="$addr"
      names="''${names:+$names, }$name"
    done
    if [ -n "$names" ]; then
      printf '\U000f00af %s\n' "$names"
    else
      printf '\U000f00af\n'
    fi
  }

  case "''${1:-}" in
    --bar-status)
      bar_status
      ;;
    --watch)
      # dbus-monitor falls back to eavesdropping on this bus (the
      # stderr notice about it is suppressed); the reply stays
      # unbuffered, so each matching change signals mangobar at once.
      ${pkgs.dbus}/bin/dbus-monitor --system \
        "type='signal',sender='org.bluez',interface='org.freedesktop.DBus.Properties',member='PropertiesChanged'" \
        2>/dev/null \
        | while IFS= read -r line; do
            case "$line" in
              *'"Powered"'* | *'"Connected"'* | *'"Alias"'*) signal_bar ;;
            esac
          done
      ;;
    *)
      echo "usage: bluetooth-status [--bar-status|--watch]" >&2
      exit 2
      ;;
  esac
''
