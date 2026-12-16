# Luciole file manager: config, palette, archive/thumbnail helpers and MIME
# defaults.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Luciole's built-in thumbnail decoders cover images, video and PDFs but
  # not EPUB, so register a .thumbnailer that extracts the OPF cover image;
  # Luciole runs installed thumbnailers sandboxed via bwrap (see below).
  epubThumbnailer = pkgs.writeShellApplication {
    name = "luciole-epub-thumbnailer";
    # coreutils/gnused/gnugrep are declared explicitly: the script uses
    # sed, grep, head, tr, mktemp, cp and timeout, and must not depend on
    # whatever PATH the thumbnailer happens to inherit.
    runtimeInputs = with pkgs; [
      coreutils
      gnugrep
      gnused
      unzip
      ffmpeg
      glycin-thumbnailer
    ];
    text = builtins.readFile ../../scripts/epub-thumbnailer.sh;
  };

  # "Convert to PDF" custom script for Luciole's Scripts submenu: one PDF
  # per selected file, next to the original. The script itself is read-only
  # in the store and runs each converter in a bubblewrap sandbox (see the
  # header of luciole-to-pdf.sh), so documents are parsed without access to
  # the home directory, the network, or write access to the originals.
  toPdf = pkgs.writeShellApplication {
    name = "luciole-convert-to-pdf";
    runtimeInputs = with pkgs; [
      bash
      bubblewrap
      coreutils
      img2pdf
      libreoffice
      libnotify
    ];
    text = builtins.readFile ../../scripts/luciole-to-pdf.sh;
  };

  # D-Bus-activated luciole services (the FileChooser portal backend and
  # the FileManager1 "Show in folder" service) inherit WAYLAND_DISPLAY
  # from the user manager, where mango's exec_once imports it at login.
  # After a `nixos-rebuild switch` that import is gone again (the
  # manager block reverts to the empty pam-seeded values; verified
  # live), luciole exits with "failed to connect to Wayland display",
  # xdg-desktop-portal does not fall back to the gtk backend on
  # activation failure, and Qt file dialogs such as KeePassXC's Open
  # Database silently do nothing. Re-derive the socket from
  # $XDG_RUNTIME_DIR when the variable is empty or unset (wayland-0
  # first, as wlroots creates it; *.lock files are not sockets); a
  # correct inherited value passes through unchanged.
  lucioleDbusWrapper = pkgs.writeShellApplication {
    name = "luciole-dbus-wrapper";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      if [ -z "''${WAYLAND_DISPLAY:-}" ]; then
        for socket in "''${XDG_RUNTIME_DIR:-}"/wayland-0 "''${XDG_RUNTIME_DIR:-}"/wayland-*; do
          case "$socket" in
            *.lock) continue ;;
          esac
          if [ -S "$socket" ]; then
            WAYLAND_DISPLAY="''${socket##*/}"
            break
          fi
        done
        export WAYLAND_DISPLAY
      fi
      exec ${pkgs.luciole}/bin/luciole "$@"
    '';
  };
in
{
  # Helpers register .thumbnailer entries and provide terminal commands;
  # bwrap is needed to sandbox the thumbnailers.
  home.packages = with pkgs; [
    luciole

    ffmpegthumbnailer
    poppler-utils
    bubblewrap
    glycin-loaders

    _7zz
    p7zip
    zip
    unzip
    libarchive
    unrar
    lz4
  ];

  # HM owns config.toml; GUI overrides in settings.toml still win.
  xdg.configFile."luciole/config.toml".source =
    (pkgs.formats.toml { }).generate "luciole-config.toml"
      {
        schema_version = 1;
        browser = {
          chooser_view_mode = "grid";
          color_scheme = "dark";
          corner_radius_scale = 0.0;
          reduce_animations = true;
          remember_folder_views = true;
          show_hidden = false;
          show_permanent_deletion = true;
          terminal_command = "foot";
          thumbnail_policy = "all";
          # Default 64 MiB skips large scanned PDFs (e.g. First Aid 1/2 at
          # 80/162 MiB); raising it only widens the source-size gate, the
          # decoder's own memory/CPU/output budgets still apply.
          thumbnail_max_file_mib = 256;
          # Default 1024 MiB bounds the shared thumbnail cache (oldest
          # pruned first); 5 GiB keeps the growing book/photo thumbnails.
          thumbnail_cache_mib = 5120;
          view_mode = "grid";
        };
      };

  # Luciole is Noctalia-rendered, so Stylix's GTK/Qt targets cannot colour it.
  xdg.configFile."luciole/colors.toml".source =
    (pkgs.formats.toml { }).generate "luciole-colors.toml"
      (
        let
          inherit (config.lib.stylix.colors.withHashtag)
            base00
            base01
            base02
            base03
            base04
            base05
            base06
            base08
            base0A
            base0B
            base0C
            ;
          palette = {
            primary = base0B;
            on_primary = base00;
            primary_container = base01;
            on_primary_container = base05;
            secondary = base0C;
            on_secondary = base00;
            secondary_container = base01;
            on_secondary_container = base05;
            tertiary = base0A;
            on_tertiary = base00;
            tertiary_container = base01;
            on_tertiary_container = base05;
            error = base08;
            on_error = base00;
            error_container = base01;
            on_error_container = base08;
            surface = base00;
            surface_container_low = base01;
            surface_container = base01;
            surface_container_high = base02;
            surface_container_highest = base03;
            on_surface = base05;
            on_surface_variant = base04;
            outline_variant = base02;
            hover = base02;
            on_hover = base06;
            shadow = "#000000";
            scrim = "#000000";
          };
        in
        {
          colors = palette;
          dark = palette;
        }
      );

  # Convert-selected-files-to-PDF script (see toPdf above). Luciole accepts
  # symlinks to read-only declarative targets, provided the scripts folder
  # itself is not group/other-writable, which Home Manager's dirs satisfy.
  xdg.dataFile."luciole/scripts/convert-to-pdf".source = "${toPdf}/bin/luciole-convert-to-pdf";

  # EPUB cover thumbnailer (see epubThumbnailer above); user thumbnailers
  # take precedence over the profile's ffmpegthumbnailer video/audio entries.
  xdg.dataFile."thumbnailers/luciole-epub.thumbnailer".text = ''
    [Thumbnailer Entry]
    TryExec=${epubThumbnailer}/bin/luciole-epub-thumbnailer
    Exec=${epubThumbnailer}/bin/luciole-epub-thumbnailer %i %o %s
    MimeType=application/epub+zip;
  '';

  # Luciole opens directories and the archives its desktop entry declares.
  xdg.mimeApps = {
    enable = true;
    defaultApplications = lib.genAttrs [
      "inode/directory"
      "application/zip"
      "application/x-tar"
      "application/x-7z-compressed"
      "application/vnd.rar"
      "application/x-rar"
      "application/x-rar-compressed"
      "application/x-compressed-tar"
      "application/x-bzip2-compressed-tar"
      "application/x-bzip-compressed-tar"
      "application/x-xz-compressed-tar"
      "application/x-zstd-compressed-tar"
      "application/gzip"
      "application/x-bzip2"
      "application/x-xz"
      "application/zstd"
    ] (_: [ "dev.noctalia.luciole.desktop" ]);
  };

  # User-dir services shadow the system ones for "Show in folder" and
  # the FileChooser portal; both run through lucioleDbusWrapper so a
  # lost WAYLAND_DISPLAY in the user manager cannot strand them.
  xdg.dataFile."dbus-1/services/org.freedesktop.FileManager1.service".text =
    "[D-BUS Service]\nName=org.freedesktop.FileManager1\nExec=${lucioleDbusWrapper}/bin/luciole-dbus-wrapper --file-manager-service\n";
  xdg.dataFile."dbus-1/services/org.freedesktop.impl.portal.desktop.luciole.service".text =
    "[D-BUS Service]\nName=org.freedesktop.impl.portal.desktop.luciole\nExec=${lucioleDbusWrapper}/bin/luciole-dbus-wrapper --file-chooser-service\n";

  # Both common and mango portals are needed; the mango file is selected whole.
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.luciole ];
    config = {
      common."org.freedesktop.impl.portal.FileChooser" = [
        "luciole"
        "gtk"
      ];
      mango = {
        default = [ "gtk" ];
        "org.freedesktop.impl.portal.FileChooser" = [
          "luciole"
          "gtk"
        ];
        "org.freedesktop.impl.portal.ScreenCast" = [ "wlr" ];
        "org.freedesktop.impl.portal.Screenshot" = [ "wlr" ];
        "org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
        "org.freedesktop.impl.portal.Inhibit" = [ ];
      };
    };
  };
}
