# Mangobar status bar: modules, click actions and its Stylix-derived stylesheet.
# Owns the GUI tools its modules launch.
{
  config,
  inputs,
  pkgs,
  ...
}:

let
  # Upstream's tray lookup shares one 200k-entry scan budget across every
  # icon-theme stage, so the ~296k-entry Gruvbox theme exhausts it before the
  # hicolor fallback (e.g. LocalSend's Flatpak tray icon) is ever searched
  # and those icons render as gray placeholder squares. The patch resets
  # the budget per basedir and per fallback stage, keeping the per-scan cap,
  # and adds a hard 800k-entry total cap per lookup so the resets cannot
  # multiply one uncached lookup's worst-case scan without bound.
  #
  # mangobar-block-rt-signals.patch: block RT signals in main() until the
  # custom-module handlers are installed late in startup. An early
  # SIGRTMIN+8 from boot-time mic/camera probes otherwise kills the bar
  # (default: terminate) and RestartSec=3 blanks it for seconds.
  mangobarPatched =
    (inputs.mangobar.packages.${pkgs.stdenv.hostPlatform.system}.mangobar).overrideAttrs
      (old: {
        patches = (old.patches or [ ]) ++ [
          ../../patches/mangobar-icon-budget.patch
          ../../patches/mangobar-block-rt-signals.patch
        ];
      });

  # Mic/camera privacy indicator (custom/devices below): the watcher
  # binary from mic-notify.nix/camera-notify.nix, in --bar-status mode.
  deviceNotify = import ../../pkgs/usage-notify-package.nix { inherit pkgs; };

  # Caffeine indicator (custom/caffeine below): the toggle/status script
  # from pkgs/caffeine-package.nix; its --bar-status prints the coffee
  # icon only while caffeine.service is active.
  caffeine = import ../../pkgs/caffeine-package.nix { inherit pkgs; };

  # Airplane indicator (custom/airplane below): the toggle/status script
  # from pkgs/airplane-package.nix; its --bar-status prints the plane
  # icon only while airplane mode is on.
  airplane = import ../../pkgs/airplane-package.nix { inherit pkgs; };

  # Bluetooth indicator (custom/bluetooth below): the status/watch
  # script from pkgs/bluetooth-package.nix; the bluetooth-bar service
  # (bluetooth.nix) signals the bar on BlueZ changes.
  bluetooth = import ../../pkgs/bluetooth-package.nix { inherit pkgs; };
in
{
  home.packages = with pkgs; [
    pavucontrol
    networkmanagerapplet
  ];

  services.mangobar = {
    enable = true;
    package = mangobarPatched;
    systemdTarget = "mango-session.target";

    settings = {
      layer = "top";
      height = 30;
      buffer-scale = 1;

      modules-left = [
        "workspaces"
      ];
      modules-center = [ ];
      modules-right = [
        "tray"
        "custom/caffeine"
        "custom/airplane"
        "custom/devices"
        "custom/bluetooth"
        "pulseaudio"
        "network"
        "backlight"
        "battery"
        "clock#date"
        "clock#time"
      ];

      workspaces = {
        hide-empty = true;
        overview-label = "OVERVIEW";
        on-click = "activate";
        on-click-right = "toggle";
      };

      layout = {
        format = "{}";
      };

      window = {
        format = "{}";
      };

      keyboardlayout = {
        format = "{short}";
      };

      network = {
        format = "net:{status} ({type})";
        format-wifi = "net:{strength}%";
        format-disconnected = "net:{status}";
        icon-wifi = "󰖩";
        icon-ethernet = "󰈀";
        icon-disconnected = "󰖪";
        signal-icons = [
          "󰤯"
          "󰤟"
          "󰤢"
          "󰤥"
          "󰤨"
        ];
        # nm-applet needs a tray host, so nmtui edits connections here.
        on-click = "nm-connection-editor";
      };

      hideclients = {
        format = " {}";
      };

      cpu = {
        format = " {load}%";
      };

      memory = {
        format = " {}%";
      };

      backlight = {
        format = "bright:{percent}%";
        icons = [
          "󰃚"
          "󰃛"
          "󰃜"
          "󰃝"
          "󰃞"
          "󰃟"
        ];
        scroll-step = 2;
      };

      # Caffeine indicator: present only while caffeine.service is active
      # (--bar-status prints the nf-dev-coffeescript icon, U+E751, and no
      # text; empty when off). The toggle script signals SIGRTMIN+9 after
      # every start/stop (see pkgs/caffeine-package.nix). No interval:
      # no polling.
      "custom/caffeine" = {
        exec = "${caffeine} --bar-status";
        format = "{}";
        signal = 9; # must match bar_signal in pkgs/caffeine-package.nix
      };

      # Airplane indicator: present only while airplane mode is on
      # (--bar-status prints the plane icon, U+F072, and no text; empty
      # when off). The toggle script signals SIGRTMIN+10 after every
      # radio change (see pkgs/airplane-package.nix). No interval: no
      # polling.
      "custom/airplane" = {
        exec = "${airplane} --bar-status";
        format = "{}";
        signal = 10; # must match bar_signal in pkgs/airplane-package.nix
      };

      # Bluetooth indicator: present only while the adapter is powered
      # (--bar-status prints the nf-md-bluetooth icon, U+F00AF, alone
      # with nothing connected and followed by the connected devices'
      # names otherwise; empty while off). The bluetooth-bar watcher
      # (bluetooth.nix) signals SIGRTMIN+11 on BlueZ Powered/Connected/
      # Alias changes to re-run it. No interval: no polling.
      "custom/bluetooth" = {
        exec = "${bluetooth} --bar-status";
        format = "{}";
        signal = 11; # must match bar_signal in pkgs/bluetooth-package.nix
        on-click = "foot -e bluetui";
      };

      # Privacy indicator: present only while the mic/camera is actually
      # in use. --bar-status prints nothing when both are idle (mangobar
      # then shows no entry) and "mic"/"cam" labels when active; the
      # mic/camera watcher services publish state files and signal
      # SIGRTMIN+8 on every change to re-run it. No interval: no polling.
      "custom/devices" = {
        exec = "${deviceNotify}/bin/device-usage-notify --bar-status";
        format = "{}";
        signal = 8; # must match BAR_SIGNAL_OFFSET in usage-notify.c
      };

      pulseaudio = {
        format = "vol:{volume}% {bt}";
        format-muted = "󰝟 {volume}% {bt}";
        icons = [
          "󰝟"
          "󰕿"
          "󰕾"
        ];
        scroll-step = 5;
        max-volume = 150;
        on-click = "pavucontrol";
      };

      battery = {
        format = "{status}:{percent}%";
        icons = [
          "󰂎"
          "󰁺"
          "󰁻"
          "󰁼"
          "󰁽"
          "󰁾"
          "󰁿"
          "󰂀"
          "󰂁"
          "󰂂"
          "󰁹"
        ];
      };

      "clock#date" = {
        format = "| {:L%A}, {:L%d/%m/%y}";
        format-alt = "| {:L%A}, {:L%d/%b/%y}";
      };

      "clock#time" = {
        format = "| {:L%H:%M}";
      };

      tray = {
        icon-size = 25;
        spacing = 10;
      };
    };
  };

  xdg.configFile."mangobar/style.css".text =
    let
      inherit (config.lib.stylix.colors.withHashtag)
        base00
        base04
        base05
        base08
        base0A
        base0B
        base0D
        ;

      # Darker than foot's base00 so a fullscreen terminal does not blend in.
      barBg = "#1d2021";
    in
    ''
      * {
        font-family: "JetBrainsMono Nerd Font Propo", monospace;
        font-size: 21px;
        padding: 0 10px;
        margin: 0;
        border-radius: 0;
        color: ${base05};
        background-color: ${barBg};
      }

      #bar {
        padding: 0;
        margin: 0;
        background-color: ${barBg};
        color: ${base05};
      }

      #tags {
        padding: 0 12px;
        margin: 0;
        border-radius: 0;
        background-color: ${barBg};
        color: ${base04};
      }

      #tags.occupied {
        background-color: ${barBg};
        color: ${base04};
      }

      #tags.empty {
        background-color: ${barBg};
        color: ${base04};
      }

      #tags.active {
        background-color: ${base0B};
        color: ${base00};
      }

      #tags.urgent {
        background-color: ${base08};
        color: ${base00};
      }

      #title {
        background-color: ${base0B};
        color: ${base00};
      }

      #modules-left,
      #modules-center,
      #modules-right,
      #layout,
      #overview,
      #pulseaudio,
      #volume,
      #backlight,
      #brightness,
      #clock,
      #clock.date,
      #clock.time,
      #tray,
      #custom-power {
        background-color: ${barBg};
        color: ${base05};
      }

      /* List every link state: mangobar applies #network.<state> last. */
      #network,
      #network.connected,
      #network.disconnected,
      #network.wifi,
      #network.ethernet {
        background-color: ${barBg};
        color: ${base08};
      }

      #battery {
        background-color: ${barBg};
        color: ${base0D};
      }

      /* Only rendered while mic/camera is active or caffeine/airplane is
         on or Bluetooth is powered (empty otherwise), so always the
         earthy Gruvbox yellow (base0A). */
      #custom-devices,
      #custom-caffeine,
      #custom-airplane,
      #custom-bluetooth {
        background-color: ${base0A};
        color: ${base00};
      }

      #overview {
        background-color: ${base0B};
        color: ${base00};
      }

      menu {
        background-color: ${barBg};
        border-radius: 0;
      }

      menuitem {
        color: ${base05};
      }

      menuitem:hover {
        background-color: ${base0B};
        color: ${base00};
      }
    '';
}
