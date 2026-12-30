# Home Manager entry point: external modules, user-wide settings and session
# services.
{
  config,
  inputs,
  pkgs,
  nixvim,
  nix-index-database,
  t3code-nix,
  ...
}:

{
  imports = [
    inputs.mango.hmModules.mango
    nixvim.homeModules.nixvim
    inputs.nix-flatpak.homeManagerModules.nix-flatpak
    nix-index-database.homeModules.default
    inputs.mangobar.homeManagerModules.default
    inputs.badged.homeManagerModules.default
    t3code-nix.homeModules.default
    ./apps
    ./flatpak.nix
    ./fonts.nix
    ./stylix.nix
  ];

  # badged is this session's polkit authentication agent: it registers on
  # the session bus so pkexec and other polkit clients (e.g. the tofi
  # battery-limit toggle) can prompt for admin authentication. Without
  # it, privileged helpers would fail instead of prompting.
  services.badged = {
    enable = true;
    package = (inputs.badged.packages.${pkgs.stdenv.hostPlatform.system}.badged).overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [
        ../patches/badged-resizable.patch
        ../patches/badged-event-driven.patch
      ];
    });
  };

  programs.nix-index-database.comma.enable = true;

  xdg.userDirs = {
    enable = true;

    download = "${config.home.homeDirectory}/Downloads";
    documents = "${config.home.homeDirectory}/Documents";
    videos = "${config.home.homeDirectory}/Videos";
    music = "${config.home.homeDirectory}/Music";
    pictures = "${config.home.homeDirectory}/Pictures";
    projects = "${config.home.homeDirectory}/Projects";
  };

  home.activation.createScreenshotDir =
    inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ]
      ''
        mkdir -p "$HOME/Pictures/Screenshots"
      '';

  home.packages = with pkgs; [
    wlr-randr
    kdePackages.kdeconnect-kde
  ];

  xdg.configFile."systemd/user/gcr-ssh-agent.service.d/override.conf".text = ''
    [Install]
    WantedBy=
  '';

  # Kanshi drives Mango's wlr-output-management; Mango's hotplug is the fallback.
  # eDP-1 is 1920x1080, so an external sits at x=1920; "*" matches any one output.
  services.kanshi = {
    enable = true;
    systemdTarget = "mango-session.target";
    settings = [
      {
        profile.name = "laptop";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "enable";
            mode = "preferred";
            position = "0,0";
            scale = 1.0;
          }
        ];
      }
      {
        profile.name = "laptop+external";
        profile.outputs = [
          {
            criteria = "eDP-1";
            status = "enable";
            mode = "preferred";
            position = "0,0";
            scale = 1.0;
          }
          {
            criteria = "*";
            status = "enable";
            mode = "preferred";
            position = "1920,0";
            scale = 1.0;
          }
        ];
      }
      {
        profile.name = "external-only";
        profile.outputs = [
          {
            criteria = "*";
            status = "enable";
            mode = "preferred";
            position = "0,0";
            scale = 1.0;
          }
        ];
      }
    ];
  };

  home.stateVersion = "26.11";
}
