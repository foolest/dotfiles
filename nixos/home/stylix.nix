# Home Manager side of Stylix: local theming tweaks (GTK dark, icon paths,
# target overrides). The palette itself comes from ../stylix.nix.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Stylix's KDE target (enabled by default) puts a kdeglobals -- fonts and
  # the colour-scheme name under [UiSettings], but no [General] ColorScheme
  # or [Colors:*] values -- in an XDG_CONFIG_DIRS package, and ships the
  # actual scheme only inside its look-and-feel package, which just
  # plasma-apply-lookandfeel applies. Outside a Plasma session that never
  # runs (Mango here), so Kirigami/QML apps such as KDE Connect, which take
  # their colours from kdeglobals/KColorScheme instead of qt6ct/Kvantum,
  # fall back to a hardcoded light palette. Deploy Stylix's own generated
  # scheme, merged into ~/.config/kdeglobals, so those apps match the rest.
  stylixKdeConfig = lib.findFirst (
    dir: lib.hasSuffix "stylix-kde-config" dir
  ) null config.xdg.systemDirs.config;
  stylixKdeTheme = lib.findFirst (
    p: lib.hasSuffix "stylix-kde-theme" (p.name or "")
  ) null config.home.packages;
  # Same slug Stylix derives for its scheme file name.
  colorschemeSlug = lib.concatStrings (
    lib.filter lib.isString (builtins.split "[^a-zA-Z]" config.lib.stylix.colors.scheme)
  );
  hasKdeTheme = stylixKdeConfig != null && stylixKdeTheme != null;
in
{
  # Writes the dark preference GTK apps, Flatpaks and luciole read.
  gtk.colorScheme = "dark";

  # Stylix enables qt6ct's custom palette without supplying colors, so
  # qt6ct derives one where selected text is unreadable (cream on tan).
  # Give it an explicit scheme mapped from the Kvantum theme colors, with
  # the KDE scheme's selection pair (base0D background, base00 text).
  qt.qt6ctSettings.Appearance.color_scheme_path = "${config.xdg.configHome}/qt6ct/colors/gruvbox.conf";
  # Qt apps here load the qt5ct platform theme (session env), which reads
  # qt5ct.conf instead — give it the same scheme file.
  qt.qt5ctSettings.Appearance.color_scheme_path = "${config.xdg.configHome}/qt6ct/colors/gruvbox.conf";

  xdg.configFile."qt6ct/colors/gruvbox.conf".text =
    let
      inherit (config.lib.stylix.colors.withHashtag)
        base00
        base01
        base02
        base03
        base04
        base05
        base0D
        base0E
        ;
      active = [
        base05
        base02
        base03
        base03
        base00
        base00
        base05
        base05
        base05
        base00
        base01
        base00
        base0D
        base00
        base0D
        base0E
        base01
        base00
        base00
        base05
        base04
      ];
      # Inactive: dimmer highlight (base03) with normal text on top.
      inactive =
        lib.take 12 active
        ++ [
          base03
          base05
        ]
        ++ lib.drop 14 active;
      # Disabled: text roles in base04, dim highlight.
      disabled = [
        base04
        base02
        base03
        base03
        base00
        base00
        base04
        base04
        base04
        base00
        base01
        base00
        base03
        base04
        base04
        base04
        base01
        base00
        base00
        base04
        base04
      ];
      joined = builtins.concatStringsSep ", ";
    in
    ''
      [ColorScheme]
      active_colors=${joined active}
      inactive_colors=${joined inactive}
      disabled_colors=${joined disabled}
    '';

  # Stylix's kdeglobals (fonts, cursor) plus its generated colour scheme
  # ([General] ColorScheme and the [Colors:*] groups Kirigami reads), and
  # the Stylix icon theme KF6 apps look up here rather than in qt6ct.conf.
  xdg.configFile."kdeglobals" = lib.mkIf hasKdeTheme {
    text =
      builtins.readFile "${stylixKdeConfig}/kdeglobals"
      + "\n[Icons]\nTheme=${config.stylix.icons.dark}\n"
      + builtins.readFile "${stylixKdeTheme}/share/color-schemes/${colorschemeSlug}.colors";
  };

  # Symlink icons into ~/.local/share/icons so Flatpaks can see them.
  xdg.dataFile = {
    "icons/Gruvbox-Plus-Dark".source = "${pkgs.gruvbox-plus-icons}/share/icons/Gruvbox-Plus-Dark";
    "icons/breeze-dark".source = "${pkgs.gruvbox-plus-icons}/share/icons/breeze-dark";
  }
  // lib.optionalAttrs hasKdeTheme {
    "color-schemes/${colorschemeSlug}.colors".source =
      "${stylixKdeTheme}/share/color-schemes/${colorschemeSlug}.colors";
  };

  stylix.targets = {
    gtk = {
      # Override Stylix's blue with the green accent, including GTK4 variables.
      extraCss =
        let
          inherit (config.lib.stylix.colors.withHashtag) base00 base0B;
        in
        ''
          @define-color accent_color ${base0B};
          @define-color accent_bg_color ${base0B};
          @define-color accent_fg_color ${base00};
          @define-color blue_1 ${base0B};
          @define-color blue_2 ${base0B};
          @define-color blue_3 ${base0B};
          @define-color blue_4 ${base0B};
          @define-color blue_5 ${base0B};

          :root {
            --accent-bg-color: ${base0B};
            --accent-fg-color: ${base00};
            --accent-color: ${base0B};
            --accent-blue: ${base0B};
          }

          scale highlight,
          progressbar progress {
            background-color: ${base0B};
          }

          *,
          window.background,
          dialog,
          popover,
          menu,
          tooltip,
          button,
          entry,
          spinbutton,
          scrollbar trough,
          switch,
          check,
          radio {
            border-radius: 0;
          }
        '';

      # Needed so Flatpaks load the themed GTK runtime.
      flatpakSupport.enable = true;
    };

    # Kvantum's SVG paints selected/pressed itemview and button faces with
    # base04 (tan), under cream text — unreadable in e.g. Partition
    # Manager's device list, whatever the qt5ct/qt6ct palette says. Darken
    # base04 to base03 for the Qt target only.
    qt.colors.override =
      let
        c = config.lib.stylix.colors;
      in
      {
        base04 = c.base03;
        base04-hex = c.base03-hex;
        base04-hex-r = c.base03-hex-r;
        base04-hex-g = c.base03-hex-g;
        base04-hex-b = c.base03-hex-b;
        base04-hex-bgr = c.base03-hex-bgr;
        base04-rgb-r = c.base03-rgb-r;
        base04-rgb-g = c.base03-rgb-g;
        base04-rgb-b = c.base03-rgb-b;
        base04-dec-r = c.base03-dec-r;
        base04-dec-g = c.base03-dec-g;
        base04-dec-b = c.base03-dec-b;
      };

    # Nixvim uses its own gruvbox theme (apps/nixvim.nix).
    nixvim.enable = false;

    # Stylix's old river/sway targets apply even when the WM is absent.
    river.enable = false;
    sway.enable = false;
  };
}
