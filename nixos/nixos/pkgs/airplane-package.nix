# Airplane mode script: toggle the radios from the tofi power menu and
# report mangobar state.
#
# On: NetworkManager radios off (Wi-Fi + WWAN; no WWAN hardware here) and
# Bluetooth rfkill-blocked, since NetworkManager does not control it. Off:
# radios on and the rfkill block lifted — BlueZ stays powered off
# (powerOnBoot = false in configuration.nix), so Bluetooth is not switched
# back on.
#
# "On" means the Wi-Fi radio is disabled and no Bluetooth device is
# unblocked (vacuously true with no Bluetooth hardware). That definition
# drives both the toggle direction and --bar-status, so with only one
# radio off by hand the next toggle completes airplane mode instead of
# undoing half of it. Toggling signals mangobar (SIGRTMIN+10, see
# signal_bar) after the radios settle, so its custom/airplane module
# re-runs --bar-status against the settled state.
{ pkgs }:
pkgs.writeShellScript "airplane" ''
  set -euo pipefail
  nmcli="${pkgs.networkmanager}/bin/nmcli"
  rfkill="${pkgs.util-linux}/bin/rfkill"
  notify_send="${pkgs.libnotify}/bin/notify-send"
  # Must match "signal" in mangobar.nix (custom/airplane).
  bar_signal=10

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

  bt_present() {
    [ -n "$("$rfkill" list bluetooth 2>/dev/null)" ]
  }

  is_on() {
    [ "$("$nmcli" radio wifi 2>/dev/null)" = disabled ] || return 1
    case "$("$rfkill" list bluetooth 2>/dev/null)" in
      *"Soft blocked: no"*) return 1 ;;
    esac
  }

  case "''${1:-toggle}" in
    --bar-status)
      # Plane icon only (U+F072), no text; empty when off so mangobar
      # renders no entry (same contract as custom/caffeine).
      if is_on; then
        printf '\uf072\n'
      fi
      ;;
    toggle)
      # Serialise concurrent toggles, like caffeine.toggle: without the
      # lock, two racing check-then-act sequences can end in a state
      # neither invocation intended.
      if [ -n "''${XDG_RUNTIME_DIR:-}" ]; then
        exec 9>"$XDG_RUNTIME_DIR/airplane-toggle.lock"
        ${pkgs.util-linux}/bin/flock 9
      fi
      rc=0
      if is_on; then
        "$nmcli" radio all on || rc=1
        if bt_present; then
          "$rfkill" unblock bluetooth || rc=1
        fi
        signal_bar
        if [ "$rc" -eq 0 ]; then
          "$notify_send" --app-name=Airplane "Airplane mode off" >/dev/null 2>&1 || true
        else
          "$notify_send" --app-name=Airplane "Could not disable airplane mode" >/dev/null 2>&1 || true
        fi
      else
        "$nmcli" radio all off || rc=1
        if [ "$rc" -eq 0 ] && bt_present; then
          "$rfkill" block bluetooth || rc=1
        fi
        signal_bar
        if [ "$rc" -eq 0 ]; then
          "$notify_send" --app-name=Airplane "Airplane mode on" >/dev/null 2>&1 || true
        else
          "$notify_send" --app-name=Airplane "Could not enable airplane mode" >/dev/null 2>&1 || true
        fi
      fi
      exit "$rc"
      ;;
    *)
      echo "usage: airplane [toggle|--bar-status]" >&2
      exit 2
      ;;
  esac
''
