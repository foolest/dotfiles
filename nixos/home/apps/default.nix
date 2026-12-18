# Small user applications: shell/CLI tools, terminal, launcher, notifications
# and loose packages. Bigger apps live in dedicated files in this directory.
{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./bluetooth.nix
    ./caffeine.nix
    ./camera-notify.nix
    ./luciole.nix
    ./mango.nix
    ./mangobar.nix
    ./mic-notify.nix
    ./multimedia.nix
    ./nixvim.nix
    ./reminder.nix
    ./tasks-due-notify.nix
  ];

  # Utilities with no config of their own. Simple Scan talks to the SANE
  # backends enabled in configuration.nix. (KDE Partition Manager lives in
  # systemPackages there so its polkit/D-Bus registrations are visible.)
  home.packages = with pkgs; [
    slurp
    libnotify
    tealdeer
    libreoffice
    mousepad
    simple-scan
    mission-center
    # Nix-store CVE scanner (manual use: `vulnix --system`); no timer or
    # whitelist yet — triage a first run before automating anything.
    vulnix
  ];

  programs.fish = {
    enable = true;
    shellAliases = {
      # bat instead of cat interactively; bat stays plain when piped.
      cat = "bat";
    };
    interactiveShellInit = ''
      set fish_greeting
      bind \ef fzf-file-widget
      bind -M insert \ef fzf-file-widget
    '';
  };

  programs.fzf = {
    enable = true;
    enableFishIntegration = true;
    fileWidget.command = "${pkgs.fd}/bin/fd --type f --hidden --follow --exclude .git . $HOME";
  };

  programs.fd.enable = true;

  # Theme comes from Stylix's bat target (base16-stylix, matching the
  # system palette); only paging/decoration are set here. `cat` is
  # aliased to bat above, and bat still behaves like plain cat when
  # its output is piped rather than shown on a terminal.
  programs.bat = {
    enable = true;
    config = {
      paging = "auto";
      style = "numbers,changes,header";
    };
  };
  programs.ripgrep.enable = true;
  programs.eza = {
    enable = true;
    enableBashIntegration = true;
    enableFishIntegration = true;
    icons = "auto";
    git = true;
  };
  programs.zoxide = {
    enable = true;
    options = [
      "--cmd"
      "cd"
    ];
  };

  # Border forced to the green accent over Stylix's blue; square corners.
  # Width/height: mako's 300x100 defaults are sized for its 10pt default
  # font, but Stylix sets Inter 16 for popups, so longer bodies wrapped
  # and then clipped at the box edge/bottom. 500x260 fits ~50 chars per
  # line and ~9 lines; short notifications shrink to fit (height is a max).
  services.mako = {
    enable = true;
    settings = {
      border-color = lib.mkForce config.lib.stylix.colors.withHashtag.base0B;
      border-radius = 0;
      layer = "overlay";
      width = 500;
      height = 260;
    };
  };

  # Mako is launched by mango's exec_once (mango.nix), whose children
  # inherit WAYLAND_DISPLAY from the compositor itself. The packaged
  # mako.service instead races dbus-update-activation-environment
  # importing WAYLAND_DISPLAY into the user manager and self-skips on
  # its ExecCondition every login. Keep services.mako for the generated
  # config, but don't auto-start the unit.
  xdg.configFile."systemd/user/mako.service.d/override.conf".text = ''
    [Install]
    WantedBy=
  '';

  programs.foot = {
    enable = true;
    settings = {
      main = {
        shell = "fish";
        # Propo keeps Nerd Font icons single-width so TUIs stay aligned.
        font = lib.mkForce "JetBrainsMono Nerd Font Propo:size=${toString config.stylix.fonts.sizes.terminal}";
      };
      bell = {
        system = "no";
      };
    };
  };

  programs.tofi = {
    enable = true;
    settings = {
      anchor = "top";
      width = "100%";
      height = 34;
      horizontal = true;

      padding-top = 0;
      padding-bottom = 0;
      padding-left = 8;
      padding-right = 8;
      result-spacing = 12;
      border-width = 0;
      outline-width = 0;
      # Every tofi menu (drun, power, Wi-Fi, files, bzmenu) fuzzy-matches;
      # scripts that build tofi commands also pass --fuzzy-match explicitly.
      fuzzy-match = true;

      # Forced over Stylix's palette to keep the dwm-style accent block.
      prompt-color = lib.mkForce config.lib.stylix.colors.withHashtag.base00;
      prompt-background = lib.mkForce config.lib.stylix.colors.withHashtag.base0B;
      prompt-padding = 8;
      selection-color = lib.mkForce config.lib.stylix.colors.withHashtag.base00;
      selection-background = lib.mkForce config.lib.stylix.colors.withHashtag.base0B;
      selection-background-padding = 8;
    };
  };

  # No T3 Code telemetry: the module sets T3CODE_TELEMETRY_ENABLED=false
  # for the app, CLI and server, and the session variable below covers
  # every shell Home Manager writes vars for (fish here) plus systemd
  # user services that import them. ingest.t3.codes is also null-routed
  # in /etc/hosts (configuration.nix). This is programs.t3code-nix, the
  # namespace this flake installs through in Home Manager; Home Manager's
  # own programs.t3code has no telemetry option.
  programs.t3code-nix = {
    enable = true;
    telemetry.enable = false;
    providers = [
      "opencode"
      "codex"
    ];
  };

  home.sessionVariables.T3CODE_TELEMETRY_ENABLED = "false";

  # Mousepad is the GUI text editor; LibreOffice is the default for the
  # document types its desktop entries declare, except the ones already
  # assigned elsewhere: PDF (sioyek, flatpak.nix), images (imv,
  # multimedia.nix), archives (luciole, luciole.nix) and plain text
  # (Mousepad, below).
  xdg.mimeApps.defaultApplications =
    (lib.genAttrs [
      "text/plain"
      "application/x-zerosize"
      "text/x-shellscript"
      "application/x-shellscript"
      "text/x-csrc"
      "text/x-c++src"
      "text/x-chdr"
      "text/x-c++hdr"
      "text/x-java"
      "text/x-python"
      "text/x-ruby"
      "text/x-perl"
      "text/x-lua"
      "text/x-go"
      "text/markdown"
      "text/x-markdown"
      "text/x-tex"
      "text/x-cmake"
      "text/x-diff"
      "text/x-log"
    ] (_: [ "org.xfce.mousepad.desktop" ]))
    // (lib.genAttrs [
      "application/clarisworks"
      "application/docbook+xml"
      "application/macwriteii"
      "application/msword"
      "application/prs.plucker"
      "application/rtf"
      "application/vnd.apple.pages"
      "application/vnd.lotus-wordpro"
      "application/vnd.ms-word"
      "application/vnd.ms-word.document.macroEnabled.12"
      "application/vnd.ms-word.template.macroEnabled.12"
      "application/vnd.ms-works"
      "application/vnd.oasis.opendocument.text"
      "application/vnd.oasis.opendocument.text-flat-xml"
      "application/vnd.oasis.opendocument.text-master"
      "application/vnd.oasis.opendocument.text-master-template"
      "application/vnd.oasis.opendocument.text-template"
      "application/vnd.oasis.opendocument.text-web"
      "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
      "application/vnd.openxmlformats-officedocument.wordprocessingml.template"
      "application/vnd.palm"
      "application/vnd.stardivision.writer-global"
      "application/vnd.sun.xml.writer"
      "application/vnd.sun.xml.writer.global"
      "application/vnd.sun.xml.writer.template"
      "application/vnd.wordperfect"
      "application/wordperfect"
      "application/x-abiword"
      "application/x-aportisdoc"
      "application/x-doc"
      "application/x-extension-txt"
      "application/x-fictionbook+xml"
      "application/x-hwp"
      "application/x-iwork-pages-sffpages"
      "application/x-mswrite"
      "application/x-pocket-word"
      "application/x-sony-bbeb"
      "application/x-starwriter"
      "application/x-starwriter-global"
      "application/x-t602"
      "text/rtf"
    ] (_: [ "writer.desktop" ]))
    // (lib.genAttrs [
      "application/csv"
      "application/excel"
      "application/msexcel"
      "application/tab-separated-values"
      "application/vnd.apache.parquet"
      "application/vnd.apple.numbers"
      "application/vnd.lotus-1-2-3"
      "application/vnd.ms-excel"
      "application/vnd.ms-excel.sheet.binary.macroEnabled.12"
      "application/vnd.ms-excel.sheet.macroEnabled.12"
      "application/vnd.ms-excel.template.macroEnabled.12"
      "application/vnd.oasis.opendocument.chart"
      "application/vnd.oasis.opendocument.chart-template"
      "application/vnd.oasis.opendocument.spreadsheet"
      "application/vnd.oasis.opendocument.spreadsheet-flat-xml"
      "application/vnd.oasis.opendocument.spreadsheet-template"
      "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
      "application/vnd.openxmlformats-officedocument.spreadsheetml.template"
      "application/vnd.stardivision.calc"
      "application/vnd.stardivision.chart"
      "application/vnd.sun.xml.calc"
      "application/vnd.sun.xml.calc.template"
      "application/x-123"
      "application/x-dbase"
      "application/x-dbf"
      "application/x-dos_ms_excel"
      "application/x-excel"
      "application/x-gnumeric"
      "application/x-iwork-numbers-sffnumbers"
      "application/x-ms-excel"
      "application/x-msexcel"
      "application/x-quattropro"
      "application/x-starcalc"
      "application/x-starchart"
      "text/comma-separated-values"
      "text/csv"
      "text/spreadsheet"
      "text/tab-separated-values"
      "text/x-comma-separated-values"
      "text/x-csv"
    ] (_: [ "calc.desktop" ]))
    // (lib.genAttrs [
      "application/mspowerpoint"
      "application/vnd.apple.keynote"
      "application/vnd.ms-powerpoint"
      "application/vnd.ms-powerpoint.presentation.macroEnabled.12"
      "application/vnd.ms-powerpoint.slideshow.macroEnabled.12"
      "application/vnd.ms-powerpoint.template.macroEnabled.12"
      "application/vnd.oasis.opendocument.presentation"
      "application/vnd.oasis.opendocument.presentation-flat-xml"
      "application/vnd.oasis.opendocument.presentation-template"
      "application/vnd.openxmlformats-officedocument.presentationml.presentation"
      "application/vnd.openxmlformats-officedocument.presentationml.slide"
      "application/vnd.openxmlformats-officedocument.presentationml.slideshow"
      "application/vnd.openxmlformats-officedocument.presentationml.template"
      "application/vnd.stardivision.impress"
      "application/vnd.sun.xml.impress"
      "application/vnd.sun.xml.impress.template"
      "application/x-iwork-keynote-sffkey"
      "application/x-starimpress"
    ] (_: [ "impress.desktop" ]))
    // (lib.genAttrs [
      "application/vnd.corel-draw"
      "application/vnd.ms-publisher"
      "application/vnd.oasis.opendocument.graphics"
      "application/vnd.oasis.opendocument.graphics-flat-xml"
      "application/vnd.oasis.opendocument.graphics-template"
      "application/vnd.quark.quarkxpress"
      "application/vnd.stardivision.draw"
      "application/vnd.sun.xml.draw"
      "application/vnd.sun.xml.draw.template"
      "application/vnd.visio"
      "application/x-pagemaker"
      "application/x-stardraw"
      "application/x-wpg"
    ] (_: [ "draw.desktop" ]))
    // (lib.genAttrs [
      "application/mathml+xml"
      "application/vnd.oasis.opendocument.formula"
      "application/vnd.oasis.opendocument.formula-template"
      "application/vnd.stardivision.math"
      "application/vnd.sun.xml.math"
      "application/x-starmath"
      "text/mathml"
    ] (_: [ "math.desktop" ]))
    // (lib.genAttrs [
      "application/vnd.oasis.opendocument.base"
      "application/vnd.sun.xml.base"
    ] (_: [ "base.desktop" ]))
    // {
      "application/vnd.openofficeorg.extension" = [ "startcenter.desktop" ];
      # Keep the t3code:// handler declarative; mimeApps owns mimeapps.list.
      "x-scheme-handler/t3code" = [ "com.t3tools.T3Code.desktop" ];
    };
}
