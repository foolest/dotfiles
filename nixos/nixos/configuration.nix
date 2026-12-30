# System configuration: Nix, boot, hardware, network, locale, audio, users and
# desktop session.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  batteryLimitHelper = import ./pkgs/battery-limit-helper-package.nix { inherit pkgs; };
in
{
  imports = [
    ./hardware-configuration.nix
    ./flatpak.nix
    ./stylix.nix
    inputs.mango.nixosModules.mango
  ];

  nixpkgs.config.allowUnfree = true;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  nix.optimise = {
    automatic = true;
    dates = "weekly";
  };

  nix.gc = {
    automatic = true;
    dates = "Sun *-*-* 18:00:00";
  };

  # nix-collect-garbage prunes by age only; keep five generations here.
  systemd.services.nix-gc.preStart = ''
    ${config.nix.package}/bin/nix-env --delete-generations +5 \
      --profile /nix/var/nix/profiles/system
  '';

  systemd.timers.nix-gc.timerConfig = {
    RandomizedDelaySec = lib.mkForce "5h";
    Persistent = lib.mkForce false;
  };

  systemd.timers.nix-optimise.timerConfig = {
    OnCalendar = lib.mkForce "Sun *-*-* 19:00:00";
    RandomizedDelaySec = lib.mkForce "4h";
    Persistent = lib.mkForce false;
  };

  services.fstrim = {
    enable = true;
    interval = "Sun *-*-* 18:00:00";
  };

  systemd.timers.fstrim.timerConfig = {
    RandomizedDelaySec = lib.mkForce "5h";
    Persistent = lib.mkForce false;
  };

  environment.systemPackages = with pkgs; [
    (lib.hiPrio uutils-coreutils-noprefix)
    vim
    wget
    tpm2-tss
    sbctl
    brightnessctl
    (ffmpeg-full.override { withUnfree = true; })
    wl-clipboard
    git
    glib # gio CLI for gvfs mounts
    # KDE Partition Manager: system-wide so polkitd and the system bus can
    # see KPMCore's action (org.kde.kpmcore.externalcommand.*) and helper
    # service. In the user profile those registrations are invisible and
    # its privileged device scans fail authorization, listing no devices.
    kdePackages.partitionmanager
  ];

  # Link Glycin loaders from the user profile so gdk-pixbuf finds them.
  environment.pathsToLink = [ "/share/glycin-loaders" ];

  programs.fish.enable = true;

  boot.loader.limine = {
    enable = true;
    secureBoot.enable = true;
    # Match nix.gc's five generations.
    maxGenerations = 5;
    # Override Stylix's highlight colour with the green accent.
    style.graphicalTerminal.brightForeground = lib.mkForce config.lib.stylix.colors.base0B;
  };
  boot.loader.efi.canTouchEfiVariables = true;

  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Acer Aspire A515-45 exposes no charge thresholds; its EC health mode is
  # boolean-only and stops charging at ~80%. battery-limit.service replays
  # the toggled state (default on) at boot, so no modprobe parameter here
  # would only ever re-enable it.
  boot.kernelModules = [ "acer-wmi-battery" ];
  boot.extraModulePackages = [ config.boot.kernelPackages.acer-wmi-battery ];

  systemd.services.battery-limit = {
    description = "Apply Acer battery-limit (health mode) state";
    after = [ "systemd-modules-load.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${batteryLimitHelper} apply";
      RemainAfterExit = true;
    };
  };

  hardware.graphics.enable = true;

  # Load amdgpu in the initrd so the KMS takeover happens before
  # systemd-vconsole-setup applies the console font; loading it late in
  # stage 2 resets fbcon to the kernel's small default font.
  boot.initrd.kernelModules = [ "amdgpu" ];

  hardware.bluetooth = {
    enable = true;
    powerOnBoot = false;
  };

  services.upower.enable = true;

  programs.kdeconnect.enable = true;

  # udisks2 + gvfs: unprivileged disk/share mounts, no automount or server.
  services.udisks2.enable = true;
  services.gvfs.enable = true;

  services.gnome.gnome-keyring.enable = true;

  services.libinput.enable = true;

  services.tlp = {
    enable = true;
  };

  zramSwap.enable = true;

  networking = {
    hostName = "magi";
    networkmanager = {
      enable = true;
      wifi.macAddress = "stable-ssid";
    };
    resolvconf.dnsExtensionMechanism = false;

    # LocalSend (Flatpak): UDP 53317 multicast discovery + TCP 53317
    # transfers. The default firewall dropped both, so no device was
    # ever seen; the sandbox already shares the host network.
    firewall = {
      allowedTCPPorts = [ 53317 ];
      allowedUDPPorts = [ 53317 ];
    };

    # Belt and braces against T3 Code telemetry (see home/apps/default.nix).
    # Both families: with only an A record, AAAA lookups fall through to DNS.
    hosts = {
      "127.0.0.1" = [ "ingest.t3.codes" ];
      "::1" = [ "ingest.t3.codes" ];
    };
  };

  # Waylock's PAM service (its pam file includes the login stack).
  security.pam.services.waylock = { };

  time.timeZone = "America/Sao_Paulo";

  i18n = {
    defaultLocale = "en_US.UTF-8";
    extraLocales = [ "pt_BR.UTF-8/UTF-8" ];
    extraLocaleSettings = {
      LC_TIME = "pt_BR.UTF-8";
    };
  };

  console = {
    font = "ter-132n";
    keyMap = "br-abnt2";
    packages = with pkgs; [
      terminus_font
    ];
  };

  services.xserver.xkb.layout = "br";

  environment.sessionVariables = {
    XKB_DEFAULT_LAYOUT = "br";
    SUDO_EDITOR = "nvim";
  };

  security.rtkit.enable = true; # lets PipeWire use RT scheduling

  services.pipewire = {
    enable = true;
    pulse.enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    wireplumber.extraConfig."99-mute-microphone-by-default" = {
      # ALSA capture nodes start muted (overriding the route state WP
      # restores); unmuting with wpctl/pavucontrol still sticks for the session.
      "monitor.alsa.rules" = [
        {
          matches = [ { "node.name" = "~alsa_input.*"; } ];
          actions.update-props.mute = true;
        }
      ];
    };
  };

  # SANE backends so Simple Scan (home/apps/default.nix) can find scanners;
  # sane-airscan adds eSCL/AirScan, the protocol network scanners use.
  hardware.sane = {
    enable = true;
    extraBackends = with pkgs; [ sane-airscan ];
  };

  services.printing = {
    enable = true;
    drivers = with pkgs; [
      cups-filters
      hplip
    ];
  };

  services.avahi = {
    enable = true;
    nssmdns4 = true;
    openFirewall = true;
    settings.publish.disable-publishing = true;
  };

  users.users.user = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "video"
    ];
  };

  # GSettings backend (dconf-service) for Simple Scan, Mousepad's kin and
  # friends: their preferences need a writable settings store.
  programs.dconf.enable = true;

  security.polkit = {
    enable = true;
    enablePkexecWrapper = true;
    # No rule for the battery-limit helper: pkexec's default auth_admin
    # policy prompts via badged (services.badged in home/default.nix).
  };

  security.sudo-rs = {
    enable = true;
    execWheelOnly = true;
  };

  users.users.root.hashedPassword = "!";

  programs.mango.enable = true;

  services.displayManager.ly = {
    enable = true;
    # Gruvbox colours and a clock; 0x01 in the colour means bold.
    settings =
      let
        inherit (config.lib.stylix.colors)
          base00
          base05
          base08
          base0B
          ;
      in
      {
        bg = "0x00${base00}";
        fg = "0x00${base05}";
        border_fg = "0x00${base0B}";
        error_fg = "0x01${base08}";
        clock = "%a %d %b %H:%M";
      };
  };

  # First NixOS release installed; do not change without checking stateVersion.
  system.stateVersion = "26.11";
}
