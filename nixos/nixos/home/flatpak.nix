# Flatpak (user): installed apps, sandbox permissions and user-level portals.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  # Stylix's ~/.local/share/icons/Yaru is a symlink into /nix/store, which the
  # Flatpak sandbox cannot follow. Share the real theme dir with apps that
  # load their own Wayland cursor (Qt5's sioyek) via XCURSOR_PATH. XCURSOR_PATH
  # must list the parent icons dir: Xcursor appends "<theme>/cursors" to each
  # entry, so pointing it at the theme dir itself never resolves.
  cursorThemeDir = "${config.stylix.cursor.package}/share/icons/${config.stylix.cursor.name}";
  cursorIconsRoot = "${config.stylix.cursor.package}/share/icons";
  # GTK4 (e.g. Foliate) ignores XCURSOR_PATH/XCURSOR_THEME/XCURSOR_SIZE: its
  # Wayland backend takes the name/size from GtkSettings (which the Settings
  # portal already supplies correctly here) but searches only
  # $XDG_DATA_HOME/icons, ~/.icons and each $XDG_DATA_DIRS/icons entry for
  # <theme>/cursors. None of those held a reachable Yaru (the ~/.local/share
  # and /run/host/user-share copies are dangling store symlinks), so it fell
  # back to the runtime's Adwaita cursors.
  cursorShare = "${config.stylix.cursor.package}/share";

  # Same dangling-symlink problem for the icon theme: the
  # ~/.local/share/icons/Gruvbox-Plus-Dark symlink targets a home-manager-files
  # store path that is not mounted in the sandbox, so GTK finds no such theme
  # and icons absent from GTK's built-in fallback set (e.g. Foliate's
  # document-edit/user-bookmarks/help-about) render as image-missing.
  iconThemeShare = "${config.stylix.icons.package}/share";

  # Same dangling-symlink problem for Kvantum: ~/.config/Kvantum holds
  # symlinks into the home-manager-files store tree, and the old mount
  # pointed at ~/.local/share/Kvantum, which is empty (Stylix's Kvantum
  # files live in ~/.config/Kvantum), so Qt Flatpaks never saw the theme.
  kvantumThemeDir = config.xdg.configFile."Kvantum".source or null;
  kvantumConfig = config.xdg.configFile."Kvantum/kvantum.kvconfig".source or null;

  # Host fonts live in /nix/store dirs that the sandbox fontconfig neither
  # scans (the shared ~/.config/fontconfig symlinks dangle inside) nor can
  # reach, so Flatpaks only saw the runtime fonts and showed tofu for
  # symbols/emoji.
  fontPackages = [
    config.stylix.fonts.serif.package
    config.stylix.fonts.sansSerif.package
    config.stylix.fonts.monospace.package
    config.stylix.fonts.emoji.package
  ]
  ++ (with pkgs; [
    noto-fonts-cjk-sans
    noto-fonts-cjk-serif
    noto-fonts-monochrome-emoji
    dejavu_fonts
    corefonts
  ]);

  flatpakFontsConf = pkgs.writeText "flatpak-fonts.conf" ''
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
    <fontconfig>
      <include ignore_missing="yes">/etc/fonts/fonts.conf</include>
    ${lib.concatMapStringsSep "\n" (p: "  <dir>${p}/share/fonts</dir>") fontPackages}
    </fontconfig>
  '';

  # PDF handler wrapping Sioyek so a failed open alerts instead of
  # failing silently. Launchers (Luciole, xdg-open/gio) report success
  # as soon as the app is activated.
  pdfOpener = pkgs.writeShellApplication {
    name = "sioyek-pdf-open";
    runtimeInputs = with pkgs; [
      coreutils
      flatpak
      gnugrep
      libnotify
    ];
    text = ''
      set -uo pipefail

      notify_failure() {
        notify-send --app-name='Sioyek' --urgency=critical \
          'Could not open PDF' "$1" || true
      }

      run_sioyek() {
        local status=0
        if [ -n "''${1:-}" ]; then
          flatpak run --branch=stable --arch=x86_64 --command=sioyek \
            --file-forwarding com.github.ahrm.sioyek '@@' "$1" '@@' \
            || status=$?
        else
          flatpak run --branch=stable --arch=x86_64 --command=sioyek \
            com.github.ahrm.sioyek || status=$?
        fi
        return "$status"
      }

      file=''${1:-}

      if [ -n "$file" ]; then
        if [ ! -r "$file" ]; then
          notify_failure "$file
      The file does not exist or is not readable."
          exit 1
        fi
        if ! head -c 2048 -- "$file" | grep -a -q -F '%PDF-'; then
          notify_failure "$file
      This is not a PDF file (missing %PDF- header)."
          exit 1
        fi
        if ! tail -c 2048 -- "$file" | grep -a -q -F '%%EOF'; then
          notify_failure "$file
      The file appears incomplete or corrupted (no %%EOF marker at
      the end). If this was a download, it may have been interrupted."
          exit 1
        fi
      fi

      status=0
      run_sioyek "$file" || status=$?
      if [ "$status" -ne 0 ]; then
        if [ -n "$file" ]; then
          notify_failure "$file
      Sioyek exited unexpectedly (exit status $status). The file may
      be corrupted, or Sioyek crashed."
        else
          notify_failure "Sioyek exited unexpectedly (exit status $status)."
        fi
      fi
      exit "$status"
    '';
  };
in
{
  imports = [
    inputs.nix-flatpak.homeManagerModules.nix-flatpak
  ];

  services.flatpak = {
    update.auto = {
      enable = true;
      onCalendar = "18:00";
    };

    packages = [
      "io.gitlab.librewolf-community"
      "com.github.geigi.cozy"
      "com.github.ahrm.sioyek"
      "org.localsend.localsend_app"
      "org.keepassxc.KeePassXC"
      "net.ankiweb.Anki"
      "dev.vencord.Vesktop"
      "re.sonny.Eloquent"
      {
        appId = "com.github.johnfactotum.Foliate";
        origin = "flathub";
        # 3.2.1; pinned commits are excluded from nix-flatpak updates.
        commit = "f0ccefbb5b7b52e8e1ad7ab51db8ecc3e229a540cdfef8d2bb903762393630e6";
      }
    ];

    overrides = {
      writeMode = "merge";

      settings = {
        # KeePassXC's KDE runtime ships kde/gtk3/xdgdesktopportal platform themes but no
        # qt6ct, so the global QT_QPA_PLATFORMTHEME=qt6ct silently falls
        # back to xdgdesktopportal, whose default font ignores the
        # Inter 14 in qt6ct.conf/kdeglobals entirely. The kde theme
        # reads font/menuFont (Inter 14) from ~/.config/kdeglobals,
        # which the KDE runtime grants ro, matching native Qt apps.
        # Its only side effect is the file dialog: the kde theme
        # supplies KDE's KFileWidget picker instead of the GTK portal
        # picker the xdgdesktopportal fallback used.
        # PLASMA_INTEGRATION_USE_PORTAL routes the kde theme's dialogs
        # through xdg-desktop-portal (the gtk backend here), restoring
        # that picker while keeping the kde theme's font.
        "org.keepassxc.KeePassXC" = {
          Context = {
            shared = [ "!network" ];
          };
          Environment = {
            QT_QPA_PLATFORMTHEME = "kde";
            PLASMA_INTEGRATION_USE_PORTAL = "1";
          };
        };
        "com.github.ahrm.sioyek" = {
          Context.filesystems = [
            "xdg-downloads:ro"
          ];

        };
        # Anki's Flatpak ships no qt6ct platformtheme plugin and the KDE
        # runtime ships none either (only kde/qgtk3/xdgdesktopportal), so
        # the global QT_QPA_PLATFORMTHEME=qt6ct below silently falls back
        # to Qt's default Sans Serif 9pt for Anki's native widgets (menu
        # bar, menus, dialogs) while its web views keep their own sizes.
        # The runtime's kde theme instead reads font/menuFont from
        # ~/.config/kdeglobals (granted ro by the runtime; Stylix deploys
        # Inter 14 there, see stylix.nix), matching native Qt apps. Anki's
        # default "Anki" widget style still forces Fusion + its own
        # palette, so only the font and native dialogs/icons change.
        "net.ankiweb.Anki".Environment = {
          QT_QPA_PLATFORMTHEME = "kde";
        };
        "com.github.geigi.cozy".Context = {
          filesystems = [
            "!host"
            "xdg-music:ro"
          ];
        };
        "com.github.johnfactotum.Foliate".Context = {
          shared = [ "!network" ];
          filesystems = [ "xdg-documents:ro" ];
        };
        global = {
          Context = {
            sockets = [
              "wayland"
              "!x11"
              "fallback-x11"
            ];
            filesystems = [
              # Read-only host theme/font config so Flatpaks match the desktop.
              "xdg-config/gtk-3.0:ro"
              "xdg-config/gtk-4.0:ro"
              "xdg-config/fontconfig:ro"
              # Qt6 Flatpaks use qt6ct; Qt5 falls back from a missing theme.
              "xdg-config/qt5ct:ro"
              "xdg-config/qt6ct:ro"
              # Kvantum theme config + real dirs (see kvantumThemeDir above).
              "xdg-config/Kvantum:ro"
              # Icons from the user profile Stylix installs them into, plus
              # the real icon-theme share dir (see iconThemeShare above).
              "${config.home.homeDirectory}/.local/share/icons:ro"
              "${iconThemeShare}/icons:ro"
              "/run/host/user-share/icons:ro"
              "/run/host/share/icons:ro"
              "${cursorThemeDir}:ro"
              # Font dirs + config for FONTCONFIG_FILE below.
              "${flatpakFontsConf}:ro"
            ]
            ++ lib.map (p: "${p}/share/fonts:ro") fontPackages
            ++ lib.optional (kvantumThemeDir != null) "${kvantumThemeDir}:ro"
            ++ lib.optional (kvantumConfig != null) "${kvantumConfig}:ro";
          };
          Environment = {
            # Prepend the mounted icon-theme share dir (see iconThemeShare);
            # append the cursor share dir last (see cursorShare above).
            XDG_DATA_DIRS = "${iconThemeShare}:/app/share:/usr/share:/usr/share/runtime/share:/run/host/user-share:/run/host/share:${cursorShare}";
            XCURSOR_PATH = "/run/host/user-share/icons:/run/host/share/icons:${cursorIconsRoot}";
            # Match the host cursor (Stylix: Yaru).
            XCURSOR_THEME = config.stylix.cursor.name;
            XCURSOR_SIZE = toString config.stylix.cursor.size;
            # Qt6 only; GTK Flatpaks ignore this.
            QT_QPA_PLATFORMTHEME = "qt6ct";
            # Same FreeType and Qt fixes as fonts.nix; the sandbox has no session env.
            FONTCONFIG_FILE = "${flatpakFontsConf}";
            FREETYPE_PROPERTIES = "autofitter:no-stem-darkening=0 autofitter:darkening-parameters=500,400,1000,400,2500,400,4000,0 cff:no-stem-darkening=0 type1:no-stem-darkening=0 t1cid:no-stem-darkening=0";
            QT_NO_SYNTHESIZED_BOLD = "1";
          }
          // lib.optionalAttrs (kvantumThemeDir != null) {
            # Real Kvantum theme dir (see kvantumThemeDir above).
            KVANTUM_THEME_PATH = "${kvantumThemeDir}";
          };
        };
      };
    };
  };

  systemd.user.timers.flatpak-managed-install-timer.Timer = {
    RandomizedDelaySec = lib.mkForce "5h";
    Persistent = lib.mkForce "false";
  };

  # Sioyek (flatpak) for PDF through the alerting wrapper above, not
  # its exported entry, so failed opens notify (see pdfOpener).
  # Foliate (flatpak) for e-books.
  xdg.dataFile."applications/sioyek-notify.desktop".text = ''
    [Desktop Entry]
    Type=Application
    Name=Sioyek
    Comment=PDF viewer (Sioyek, with alerts for corrupted files)
    Exec=${pdfOpener}/bin/sioyek-pdf-open %f
    Icon=com.github.ahrm.sioyek
    Terminal=false
    Categories=Office;Viewer;
    MimeType=application/pdf;
    StartupNotify=false
  '';

  xdg.mimeApps = {
    # Ours is not Flatpak-registered, so nothing adds it for us.
    associations.added."application/pdf" = [ "sioyek-notify.desktop" ];
    defaultApplications = {
      "application/pdf" = [ "sioyek-notify.desktop" ];
    }
    // lib.genAttrs [
      "application/epub+zip"
      "application/x-mobipocket-ebook"
      "application/vnd.amazon.mobi8-ebook"
      "application/x-fictionbook+xml"
      "application/x-zip-compressed-fb2"
      "application/vnd.comicbook+zip"
    ] (_: [ "com.github.johnfactotum.Foliate.desktop" ]);
  };

  # User portals mirror the system config.
  xdg.portal = {
    enable = true;
    extraPortals = [
      pkgs.xdg-desktop-portal-wlr
      pkgs.xdg-desktop-portal-gtk
    ];
    config.common.default = [ "gtk" ];
  };
}
