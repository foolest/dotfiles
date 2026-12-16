# Caffeine mode scripts: toggle the caffeine user service, report bar state
# and gate swayidle's suspend.
#
# The service (caffeine.nix) holds a logind idle+sleep inhibitor; this
# script is the only intended way to turn it on/off (the tofi power menu).
# Toggling signals mangobar (SIGRTMIN+9, see signal_bar) after systemctl
# returns, so its custom/caffeine module re-runs --bar-status against the
# settled state.
#
# swayidle needs --suspend: it follows the compositor idle protocol and
# does not consult logind idle inhibitors, so without the gate it would
# still run `systemctl suspend` at its 15 min timeout (which logind then
# blocks opaquely). Gating here keeps that timeout a clean no-op while
# caffeine is on; the screen-off and lock timeouts are unaffected.
{ pkgs }:
pkgs.writeShellScript "caffeine" ''
  set -euo pipefail
  systemctl="${pkgs.systemd}/bin/systemctl"
  unit=caffeine.service
  # Must match "signal" in mangobar.nix (custom/caffeine).
  bar_signal=9

  signal_bar() {
    # Same mangobar lookup as usage-notify.c: scan /proc for an exe
    # whose basename is exactly "mangobar" or ".mangobar-wrapped" (the
    # latter is the nix-wrapped binary, so a comm-based pgrep misses it,
    # and a cmdline match could hit an editor merely open on a mangobar
    # file). Exact basename avoids signalling unrelated processes whose
    # binary name merely contains "mangobar".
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

  case "''${1:-toggle}" in
    --bar-status)
      # Icon only (U+E751, nf-dev-coffeescript), no text; empty when off so
      # mangobar renders no entry (same contract as custom/devices).
      if $systemctl --user is-active --quiet "$unit"; then
        printf '\n'
      fi
      ;;
    --suspend)
      if $systemctl --user is-active --quiet "$unit"; then
        exit 0
      fi
      exec $systemctl suspend
      ;;
    toggle)
      # Serialise concurrent toggles (e.g. a double-invoked power menu):
      # without the lock, two racing check-then-act sequences can end in
      # a state neither invocation intended.
      if [ -n "''${XDG_RUNTIME_DIR:-}" ]; then
        exec 9>"$XDG_RUNTIME_DIR/caffeine-toggle.lock"
        ${pkgs.util-linux}/bin/flock 9
      fi
      rc=0
      if $systemctl --user is-active --quiet "$unit"; then
        $systemctl --user stop "$unit" || rc=1
      else
        $systemctl --user start "$unit" || rc=1
      fi
      signal_bar
      if [ "$rc" -ne 0 ]; then
        printf 'caffeine: systemctl failed to toggle %s\n' "$unit" >&2
      fi
      exit "$rc"
      ;;
    *)
      echo "usage: caffeine [toggle|--bar-status|--suspend]" >&2
      exit 2
      ;;
  esac
''
