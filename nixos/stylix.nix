# Stylix: the single source of truth for theming. Palette, fonts, cursor and
# icons are set here; targets consume them (see also home/stylix.nix).
{ pkgs, ... }:

{
  stylix = {
    enable = true;

    # nixpkgs/HM are newer than Stylix's declared release; none matches yet.
    enableReleaseChecks = false;

    polarity = "dark";
    base16Scheme = "${pkgs.base16-schemes}/share/themes/gruvbox-dark-medium.yaml";

    # Neutral green accent with enough contrast on the dark background.
    override.base0B = "98971a";

    # Applied system-wide and to the compositor in apps/mango.nix.
    cursor = {
      package = pkgs.yaru-theme;
      name = "Yaru";
      size = 53;
    };

    icons = {
      enable = true;
      package = pkgs.gruvbox-plus-icons;
      dark = "Gruvbox-Plus-Dark";
      light = "Gruvbox-Plus-Light";
    };

    # Primary families live here; fallbacks stay in home/fonts.nix.
    fonts = {
      serif = {
        package = pkgs.noto-fonts;
        name = "Noto Serif";
      };
      sansSerif = {
        package = pkgs.inter;
        name = "Inter";
      };
      monospace = {
        package = pkgs.nerd-fonts.jetbrains-mono;
        name = "JetBrainsMono Nerd Font Mono";
      };
      emoji = {
        package = pkgs.noto-fonts-color-emoji;
        name = "Noto Color Emoji";
      };

      sizes = {
        applications = 14;
        desktop = 14;
        terminal = 18;
        popups = 16;
      };
    };
  };
}
